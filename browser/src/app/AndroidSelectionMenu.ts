/*
 * Android native selection menu bridge (preview / read-only UI mode).
 * Self-contained hooks — do not patch CanvasSectionContainer / CanvasTileLayer.
 */

type PendingMobileTextInputRequest = {
	docLayer: any;
	generation: number;
	targetPoint: { x: number; y: number } | null;
	startCaret: { x: number; y: number } | null;
	calcCell: { part: number; address: string; bounds: number[] } | null;
	calcCellPart: number | null;
	allowCurrentCaretFallback: boolean;
	tapResolved: boolean;
	caretConfirmed: boolean;
	timer: number;
};

class AndroidSelectionMenu {
	private static hooksInstalled = false;
	private static inputGestureHooksInstalled = false;
	private static inputLifecycleHooksInstalled = false;
	private static pendingLongPressSelection = false;
	private static selectionGestureComplete = false;
	private static nativeSelectionDragActive = false;
	/** Selection handles own their touch from handle mousedown through touchend. */
	private static writerSelectionHandleTouchActive = false;
	private static clearIosLongPressForHandle: (() => void) | null = null;
	/** A long-press range was canceled because a second finger joined it. */
	private static iosPinchCancelledLongPress = false;
	private static lastDragSelectionUpdateAt = 0;
	private static readonly dragSelectionThrottleMs = 60;
	private static lastSelectionStartAt = 0;
	private static readonly ignoreEmptyAfterStartMs = 500;
	private static selectionStartTwips: { x: number; y: number } | null = null;
	/** True once core acknowledges `selecttext start` during the current gesture. */
	private static selectionStartAcknowledged = false;
	/**
	 * Mobile long-press selects a few characters at the press point instead of
	 * extending `selecttext start` from the previous caret.
	 */
	private static localCharacterSelection = false;
	private static readonly localLongPressCharCount = 2;
	private static readonly minSelectionSpanTwips = 80;
	private static tryShowRetryTimer = 0;
	private static readonly tryShowRetryDelayMs = 100;
	private static readonly tryShowMaxRetries = 30;
	/** Nested guard for background operations that use SelectAll to read text. */
	private static programmaticSelectionSuppressionDepth = 0;
	/** Last iOS touch in CSS pixels. Used when core view coords collapse to the canvas origin. */
	private static lastIosGestureCss: { x: number; y: number } | null = null;
	/**
	 * Finger-up after a long-press still synthesizes a click. On a slide that
	 * click selects the shape and clears the text selection.
	 */
	private static suppressClickUntil = 0;
	private static pendingWriterCommentTap: {
		x: number;
		y: number;
		docLayer: any;
		commentId: string;
		commentKind: 'comment' | 'revision';
		action: 'show' | 'dismiss';
	} | null = null;
	private static androidWriterCommentTapCandidate: {
		x: number;
		y: number;
		docLayer: any;
		commentId: string;
		commentKind: 'comment' | 'revision';
	} | null = null;
	private static androidWriterCaretTapCandidate: {
		x: number;
		y: number;
		docLayer: any;
		caret: { x1: number; y1: number; x2: number; y2: number };
	} | null = null;
	private static androidWriterCaretMenuTimer = 0;
	private static iosLongPressCaretHookInstalled = false;
	private static suppressWriterCommentClick: {
		x: number;
		y: number;
		docLayer: any;
		expiresAt: number;
	} | null = null;
	private static androidKeyboardVisible = false;
	private static textInputGeneration = 0;
	private static validTextInputGeneration = 0;
	private static validTextInputDocLayer: any = null;
	private static validTextInputExpiresAt = 0;
	private static validTextInputTimer = 0;
	private static pendingTextInputRequest: PendingMobileTextInputRequest | null = null;
	private static touchGesture: {
		x: number;
		y: number;
		moved: boolean;
	} | null = null;
	private static lastTouchAt = 0;
	private static lastTouchPoint: { x: number; y: number } | null = null;
	private static lastTouchWasTap = true;
	private static preserveKeyboardDuringTouch = false;
	private static preserveKeyboardTimer = 0;

	/** True while a native long-press selection gesture is in flight. */
	static isLongPressGesturePending(): boolean {
		return AndroidSelectionMenu.pendingLongPressSelection;
	}

	/** True when core has a text range, so a shape message must not replace it. */
	static hasVisibleTextSelection(): boolean {
		return AndroidSelectionMenu.hasNonDegenerateSelection();
	}

	/** Debug trace; reaches logcat via WebChromeClient.onConsoleMessage. */
	private static debugLog(msg: string): void {
		try {
			if (typeof console !== 'undefined' && typeof console.log === 'function') {
				console.log('[selection_menu] ' + msg);
			}
		} catch (_e) {
			// Best-effort only.
		}
	}

	/**
	 * IME diagnosis channel: reaches the native debug handler (iOS NSLog
	 * "[JS] ...", Android logcat) instead of console.log, which is invisible
	 * in Xcode's console for WKWebView.
	 */
	private static imeDiagCount = 0;
	private static imeDiag(msg: string): void {
		if (AndroidSelectionMenu.imeDiagCount++ > 400) return;
		try {
			const post = (window as any).postMobileDebug;
			const line = 'ime_diag ' + msg;
			if (typeof post === 'function') post(line);
			else console.log('[ime_diag] ' + msg);
		} catch (_e) {
			// Best-effort only.
		}
	}

	static hide(): void {
		if (AndroidSelectionMenu.isIOS()) {
			MobileSelectionEvents.broadcastHide();
			return;
		}
		if (!AndroidSelectionMenu.isAndroid() || typeof window.postMobileMessage !== 'function') {
			return;
		}
		window.postMobileMessage('SELECTIONMENU hide');
	}

	/**
	 * Suppress the user-facing selection menu while AI/document services use
	 * SelectAll as an internal text-extraction mechanism. The document
	 * selection itself remains intact until the caller explicitly deselects it.
	 */
	static beginProgrammaticSelection(): void {
		AndroidSelectionMenu.programmaticSelectionSuppressionDepth++;
		AndroidSelectionMenu.clearTryShowRetry();
		AndroidSelectionMenu.hide();
	}

	static endProgrammaticSelection(): void {
		if (AndroidSelectionMenu.programmaticSelectionSuppressionDepth > 0) {
			AndroidSelectionMenu.programmaticSelectionSuppressionDepth--;
		}
		if (AndroidSelectionMenu.programmaticSelectionSuppressionDepth === 0) {
			AndroidSelectionMenu.clearTryShowRetry();
			AndroidSelectionMenu.hide();
		}
	}

	private static isProgrammaticSelectionSuppressed(): boolean {
		return AndroidSelectionMenu.programmaticSelectionSuppressionDepth > 0;
	}

	static markNativeLongPress(): void {
		// Reserved for native long-press guard extensions.
	}

	private static isKeyboardOpen(): boolean {
		return AndroidSelectionMenu.isIOS()
			? typeof MobileSelectionMenu !== 'undefined' &&
				MobileSelectionMenu.iosKeyboardOpen()
			: AndroidSelectionMenu.androidKeyboardVisible;
	}

	static onAndroidKeyboardVisibilityChanged(visible: boolean): void {
		AndroidSelectionMenu.androidKeyboardVisible = visible;
		if (!visible) {
			AndroidSelectionMenu.clearKeyboardPreservation();
		}
	}

	static onIOSKeyboardVisibilityChanged(visible: boolean): void {
		if (!visible) {
			AndroidSelectionMenu.clearKeyboardPreservation();
		}
	}

	/** Distinguish the canvas's synthetic touch click from an actual mouse click. */
	static isTouchGeneratedClick(event?: MouseEvent): boolean {
		if (!event || event.detail === 0) {
			return false;
		}
		const sourceCapabilities = (event as any).sourceCapabilities;
		if (sourceCapabilities && typeof sourceCapabilities.firesTouchEvents === 'boolean') {
			return sourceCapabilities.firesTouchEvents;
		}
		const pointerType = (event as any).pointerType;
		if (pointerType === 'touch' || pointerType === 'pen') {
			return true;
		}
		if (pointerType === 'mouse') {
			return false;
		}
		const age = Date.now() - AndroidSelectionMenu.lastTouchAt;
		const point = AndroidSelectionMenu.lastTouchPoint;
		return !!(
			AndroidSelectionMenu.lastTouchWasTap &&
			point &&
			age >= 0 &&
			age <= 700 &&
			Math.abs(event.clientX - point.x) <= 24 &&
			Math.abs(event.clientY - point.y) <= 24
		);
	}

	/** Suppress only the compatibility click belonging to a comment-info tap. */
	static shouldSuppressWriterCommentClick(event: MouseEvent): boolean {
		const pending = AndroidSelectionMenu.pendingWriterCommentTap;
		if (
			pending?.action === 'show' &&
			pending.docLayer === app.map?._docLayer &&
			Math.abs(event.clientX - pending.x) <= 24 &&
			Math.abs(event.clientY - pending.y) <= 24
		) {
			return true;
		}
		const suppression = AndroidSelectionMenu.suppressWriterCommentClick;
		if (
			!suppression ||
			Date.now() > suppression.expiresAt ||
			suppression.docLayer !== app.map?._docLayer ||
			Math.abs(event.clientX - suppression.x) > 24 ||
			Math.abs(event.clientY - suppression.y) > 24
		) {
			return false;
		}
		AndroidSelectionMenu.suppressWriterCommentClick = null;
		return true;
	}

	static shouldSuppressDocumentKeyboard(): boolean {
		return AndroidSelectionMenu.pendingWriterCommentTap?.action === 'show';
	}

	private static cancelPendingTouchForCommentInfo(): void {
		const mouseControl = app.activeDocument?.mouseControl as any;
		if (typeof mouseControl?.cancelSingleTouchForMultiTouch === 'function') {
			mouseControl.cancelSingleTouchForMultiTouch();
		}
		const sectionContainer = app.sectionContainer as any;
		if (typeof sectionContainer?.clearMousePositions === 'function') {
			sectionContainer.clearMousePositions();
		}
	}

	static isTextInputGenerationCurrent(generation: number): boolean {
		return (
			generation === AndroidSelectionMenu.validTextInputGeneration &&
			Date.now() < AndroidSelectionMenu.validTextInputExpiresAt &&
			!!app.map &&
			app.map._docLayer === AndroidSelectionMenu.validTextInputDocLayer &&
			AndroidSelectionMenu.isEditMode() &&
			!AndroidSelectionMenu.pendingLongPressSelection
		);
	}

	/** Keep focus(false) from dismissing an already-open keyboard during a touch selection. */
	static shouldPreserveKeyboardAfterTouch(): boolean {
		if (
			!AndroidSelectionMenu.preserveKeyboardDuringTouch ||
			!AndroidSelectionMenu.isKeyboardOpen() ||
			!AndroidSelectionMenu.isEditMode() ||
			!app.map
		) {
			return false;
		}
		if (
			(app.map.uiManager && app.map.uiManager.isAnyDialogOpen &&
				app.map.uiManager.isAnyDialogOpen()) ||
			(typeof JSDialog !== 'undefined' && JSDialog.IsAnyInputFocused())
		) {
			return false;
		}
		return true;
	}

	static beginTextInputRequest(
		targetPoint: { x: number; y: number } | null = null,
		allowCurrentCaretFallback: boolean = true,
	): void {
		if (
			!AndroidSelectionMenu.isMobileApp() ||
			!AndroidSelectionMenu.isEditMode() ||
			!AndroidSelectionMenu.isSelectionDoc() ||
			!app.map?._docLayer
		) {
			AndroidSelectionMenu.imeDiag(
				'request_skip mobile=' + (AndroidSelectionMenu.isMobileApp() ? 1 : 0) +
					' edit=' + (AndroidSelectionMenu.isEditMode() ? 1 : 0) +
					' seldoc=' + (AndroidSelectionMenu.isSelectionDoc() ? 1 : 0) +
					' layer=' + (app.map?._docLayer ? 1 : 0),
			);
			return;
		}
		if (AndroidSelectionMenu.isIOS()) (window as any).__coolIOSKeyboardDismissed = false;
		AndroidSelectionMenu.cancelTextInputRequest('replace');
		const isIOSCalc = AndroidSelectionMenu.isIOS() &&
			app.map.getDocType() === 'spreadsheet';
		const currentCalcCursorMatchesTarget = !isIOSCalc || !!(
			targetPoint && app.calc?.cellCursorVisible && app.calc.cellCursorRectangle &&
			app.calc.cellCursorRectangle.containsPoint([targetPoint.x, targetPoint.y])
		);
		const request = {
			docLayer: app.map._docLayer,
			generation: ++AndroidSelectionMenu.textInputGeneration,
			targetPoint,
			startCaret: app.file && app.file.textCursor && app.file.textCursor.visible
				? { x: app.file.textCursor.rectangle!.x1, y: app.file.textCursor.rectangle!.y1 }
				: null,
			allowCurrentCaretFallback,
			calcCell: app.map.getDocType() === 'spreadsheet' && app.calc?.cellCursorVisible &&
				app.calc.cellCursorRectangle && app.calc.cellAddress
				&& (!isIOSCalc || currentCalcCursorMatchesTarget)
				? {
					part: app.map._docLayer._selectedPart,
					address: app.calc.cellAddress.toArray().join(':'),
					bounds: app.calc.cellCursorRectangle.toArray(),
				}
				: null,
			calcCellPart: app.map.getDocType() === 'spreadsheet'
				? app.map._docLayer._selectedPart
				: null,
			tapResolved: false,
			caretConfirmed: false,
			timer: 0,
		};
		AndroidSelectionMenu.pendingTextInputRequest = request;
		AndroidSelectionMenu.imeDiag(
			'request_new gen=' + request.generation +
				' target=' + (targetPoint ? Math.round(targetPoint.x) + ',' + Math.round(targetPoint.y) : '-') +
				' caret=' + (request.startCaret
					? Math.round(request.startCaret.x) + ',' + Math.round(request.startCaret.y) : 'hidden'),
		);
		request.timer = window.setTimeout(() => {
			if (AndroidSelectionMenu.pendingTextInputRequest === request) {
				AndroidSelectionMenu.pendingTextInputRequest = null;
				AndroidSelectionMenu.imeDiag(
					'request_timeout gen=' + request.generation +
						' tapResolved=' + (request.tapResolved ? 1 : 0) +
						' caretConfirmed=' + (request.caretConfirmed ? 1 : 0),
				);
				AndroidSelectionMenu.releaseKeyboardPreservation(0);
			}
		}, 1000);
	}

	private static beginTextInputTap(target: { x: number; y: number }): void {
		AndroidSelectionMenu.resetForNewGesture();
		AndroidSelectionMenu.beginTextInputRequest(target);
		AndroidSelectionMenu.requestWriterKeyboardInTapGesture();
	}

	/**
	 * iOS：WKWebView 是否真正拉起软键盘，取决于 focus() 的调用栈是否源自用户
	 * 输入事件（TextInput.focus 里的原注释也这么写）。原先只有两条路径会
	 * focus：原生 hook 在 TextCursorVisibility 变为可见时触发，以及这里
	 * 250ms 单击定时器之后的 maybeShowKeyboardForTextInput。前者要求光标由
	 * 隐藏变可见，单击正文空白处时插入光标本就可见、内核不会再发一次；后者
	 * 已脱离手势。因此在单击处理链内同步补一次 focus，保证空白处单击也能
	 * 拉起键盘。
	 */
	private static requestWriterKeyboardInTapGesture(): void {
		if (!AndroidSelectionMenu.isIOS()) return;
		if (!AndroidSelectionMenu.acceptsCaretAnywhereForWriterTap()) return;
		if (AndroidSelectionMenu.isKeyboardOpen()) return;
		AndroidSelectionMenu.imeDiag('tap_gesture_focus writer');
		try {
			app.map.focus(true);
		} catch (_e) {
			// Best-effort only.
		}
	}

	static resolveTextInputTap(): void {
		const request = AndroidSelectionMenu.pendingTextInputRequest;
		if (!request) {
			AndroidSelectionMenu.imeDiag('tap_resolve no_request');
			return;
		}
		request.tapResolved = true;
		AndroidSelectionMenu.imeDiag(
			'tap_resolve gen=' + request.generation +
				' caretConfirmed=' + (request.caretConfirmed ? 1 : 0),
		);
		// Core may not emit visibility/invalidate when a tap lands on the caret
		// that is already visible. Reuse it only for a very tight caret hit.
		if (
			request.allowCurrentCaretFallback &&
			AndroidSelectionMenu.isCurrentCaretAtTap(request)
		) {
			request.caretConfirmed = true;
		}
		// 编辑态 Word：单击空白处时内核把插入点夹回原处，插入光标本就可见，
		// 不会再发一次 cursorvisible / invalidatecursor，这封回包永远等不到。
		// 用户在该位置的意图明确是正文输入，因此不再要求内核回包确认。
		if (!request.caretConfirmed && AndroidSelectionMenu.acceptsCaretAnywhereForWriterTap()) {
			request.caretConfirmed = true;
			AndroidSelectionMenu.imeDiag(
				'tap_resolve writer_optimistic gen=' + request.generation,
			);
		}
		AndroidSelectionMenu.maybeShowKeyboardForTextInput(request);
	}

	/** Capture the cell selected by a fast Calc tap when its cursor reply arrives. */
	static onIOSCalcCellCursorUpdate(): void {
		const request = AndroidSelectionMenu.pendingTextInputRequest;
		if (
			!request || request.calcCell || !AndroidSelectionMenu.isIOS() ||
			!request.targetPoint || !app.map || app.map._docLayer !== request.docLayer ||
			app.map.getDocType() !== 'spreadsheet' ||
			typeof request.calcCellPart !== 'number' ||
			request.calcCellPart !== app.map._docLayer._selectedPart ||
			!app.calc?.cellCursorVisible ||
			!app.calc.cellCursorRectangle || !app.calc.cellAddress
		) {
			return;
		}
		const bounds = app.calc.cellCursorRectangle;
		if (!bounds.containsPoint([request.targetPoint.x, request.targetPoint.y])) return;
		const targetPart = request.calcCellPart;
		if (typeof targetPart !== 'number' || !Number.isFinite(targetPart)) return;
		request.calcCell = {
			part: targetPart,
			address: app.calc.cellAddress.toArray().join(':'),
			bounds: bounds.toArray(),
		};
		if (app.file?.textCursor?.visible) AndroidSelectionMenu.onTextCaretUpdate(true);
	}

	private static getRequestCalcCell(
		request: PendingMobileTextInputRequest,
	): cool.SimpleRectangle | null {
		// Core may hide the cell cursor while the same cell is being edited.
		const snapshot = request.calcCell;
		if (
			!snapshot ||
			!app.map ||
			app.map._docLayer !== request.docLayer ||
			app.map.getDocType() !== 'spreadsheet' ||
			app.map._docLayer?._selectedPart !== snapshot.part ||
			!app.calc?.cellAddress ||
			app.calc.cellAddress.toArray().join(':') !== snapshot.address
		) {
			return null;
		}
		if (
			!AndroidSelectionMenu.isAndroid() &&
			app.calc.cellCursorVisible &&
			(!app.calc.cellCursorRectangle ||
				!app.calc.cellCursorRectangle.equals(snapshot.bounds))
		) {
			return null;
		}
		return new cool.SimpleRectangle(
			snapshot.bounds[0],
			snapshot.bounds[1],
			snapshot.bounds[2],
			snapshot.bounds[3],
		);
	}

	private static isCurrentCaretAtTap(
		request: PendingMobileTextInputRequest,
	): boolean {
		if (
			!request.targetPoint ||
			!app.map ||
			!app.file?.textCursor?.visible
		) {
			return false;
		}
		if (app.map.getDocType() === 'spreadsheet') {
			const cell = AndroidSelectionMenu.getRequestCalcCell(request);
			if (!cell || !cell.containsPoint([request.targetPoint.x, request.targetPoint.y])) {
				return false;
			}
		}
		return AndroidSelectionMenu.isCaretAtTarget(
			app.file.textCursor.rectangle,
			request.targetPoint,
		);
	}

	private static isCaretAtTarget(
		caret: any,
		targetPoint: { x: number; y: number },
	): boolean {
		const tolerance = Math.round(8 * app.pixelsToTwips);
		return (
			(
				Math.abs(targetPoint.x - caret.x1) <= tolerance ||
				// iOS Writer can keep an empty paragraph's caret at line start while
				// the tap lands in the blank body of that same empty line, within one
				// line height of it, not only within 3 pixels of the caret.
				((AndroidSelectionMenu.isIOS() || AndroidSelectionMenu.isAndroid()) && AndroidSelectionMenu.isWriterDoc() &&
					AndroidSelectionMenu.isCaretOnTapLine(caret, targetPoint))
			)
		);
	}

	private static isCaretOnTapLine(
		caret: any,
		targetPoint: { x: number; y: number },
	): boolean {
		// Allow one caret line height above and below the line box; a 3px window
		// misses blank body taps on empty paragraphs.
		const lineHeight = Math.abs(caret.y2 - caret.y1);
		const verticalTolerance = Math.max(lineHeight, Math.round(3 * app.pixelsToTwips));
		return (
			targetPoint.y >= Math.min(caret.y1, caret.y2) - verticalTolerance &&
			targetPoint.y <= Math.max(caret.y1, caret.y2) + verticalTolerance
		);
	}

	/**
	 * 编辑态 Word 中，正文（含空白区域）的单击只要被内核回包成真实插入光标，
	 * 就不再要求插入点落在点击位置上。
	 *
	 * 空文档或半页文档的正文下方空白被单击时，内核把插入点夹到最近的有效位置
	 * （空段落 / 文末），或者本就在该位置而不移动，回包坐标与点击处相距很远。
	 * 原先的几何校验会丢弃这次回包，导致单击空白处不呼出键盘。
	 *
	 * 仍然保留以下拦截：对象/图片选区（键盘交给图形选区逻辑）、长按选择、
	 * 已有文字选区、只读模式和非 Word 文档。
	 */
	private static acceptsCaretAnywhereForWriterTap(): boolean {
		return (
			AndroidSelectionMenu.isMobileApp() &&
			AndroidSelectionMenu.isWriterDoc() &&
			AndroidSelectionMenu.isEditMode() &&
			!AndroidSelectionMenu.pendingLongPressSelection &&
			!AndroidSelectionMenu.hasVisibleTextSelection() &&
			!(typeof GraphicSelection !== 'undefined' &&
				GraphicSelection.hasActiveSelection())
		);
	}

	static cancelTextInputRequest(_reason: string = 'cancel'): void {
		AndroidSelectionMenu.presentationCaretMenuGesture = null;
		AndroidSelectionMenu.presentationInputContext = null;
		const request = AndroidSelectionMenu.pendingTextInputRequest;
		if (request) {
			window.clearTimeout(request.timer);
			AndroidSelectionMenu.pendingTextInputRequest = null;
		}
		AndroidSelectionMenu.textInputGeneration++;
		AndroidSelectionMenu.validTextInputGeneration = 0;
		AndroidSelectionMenu.validTextInputDocLayer = null;
		AndroidSelectionMenu.validTextInputExpiresAt = 0;
		if (AndroidSelectionMenu.validTextInputTimer) {
			window.clearTimeout(AndroidSelectionMenu.validTextInputTimer);
			AndroidSelectionMenu.validTextInputTimer = 0;
		}
	}

	private static maybeShowKeyboardForTextInput(
		request: PendingMobileTextInputRequest,
	): void {
		if (
			AndroidSelectionMenu.pendingTextInputRequest !== request ||
			!request.tapResolved ||
			!request.caretConfirmed ||
			!app.map ||
			app.map._docLayer !== request.docLayer ||
			!AndroidSelectionMenu.isEditMode() ||
			AndroidSelectionMenu.pendingLongPressSelection
		) {
			AndroidSelectionMenu.imeDiag(
				'show_skip gen=' + request.generation +
					' stale=' + (AndroidSelectionMenu.pendingTextInputRequest !== request ? 1 : 0) +
					' resolved=' + (request.tapResolved ? 1 : 0) +
					' caret=' + (request.caretConfirmed ? 1 : 0) +
					' layer=' + (app.map && app.map._docLayer === request.docLayer ? 1 : 0) +
					' edit=' + (AndroidSelectionMenu.isEditMode() ? 1 : 0) +
					' longpress=' + (AndroidSelectionMenu.pendingLongPressSelection ? 1 : 0),
			);
			return;
		}
		window.clearTimeout(request.timer);
		AndroidSelectionMenu.pendingTextInputRequest = null;
		AndroidSelectionMenu.releaseKeyboardPreservation(800);
		if (AndroidSelectionMenu.isKeyboardOpen()) {
			AndroidSelectionMenu.imeDiag('show gen=' + request.generation + ' already_open=1');
			app.map.focus(true);
			return;
		}
		if (AndroidSelectionMenu.isIOS()) {
			AndroidSelectionMenu.imeDiag('show gen=' + request.generation + ' ios_focus=1');
			app.map.focus(true);
		} else if (typeof window.postMobileMessage === 'function') {
			AndroidSelectionMenu.validTextInputGeneration = request.generation;
			AndroidSelectionMenu.validTextInputDocLayer = request.docLayer;
			AndroidSelectionMenu.validTextInputExpiresAt = Date.now() + 1500;
			if (AndroidSelectionMenu.validTextInputTimer) {
				window.clearTimeout(AndroidSelectionMenu.validTextInputTimer);
			}
			AndroidSelectionMenu.validTextInputTimer = window.setTimeout(() => {
				if (AndroidSelectionMenu.validTextInputGeneration === request.generation) {
					AndroidSelectionMenu.validTextInputGeneration = 0;
					AndroidSelectionMenu.validTextInputDocLayer = null;
					AndroidSelectionMenu.validTextInputExpiresAt = 0;
				}
				AndroidSelectionMenu.validTextInputTimer = 0;
			}, 1500);
			AndroidSelectionMenu.imeDiag('show gen=' + request.generation + ' android_post=1');
			window.postMobileMessage('SHOWTEXTIME ' + request.generation);
		} else {
			AndroidSelectionMenu.imeDiag(
				'show gen=' + request.generation + ' no_postBridge ios=' +
					(AndroidSelectionMenu.isIOS() ? 1 : 0),
			);
		}
	}

	private static onTextCursorVisibility(event: any): void {
		AndroidSelectionMenu.onTextCaretUpdate(event?.detail?.visible === true);
	}

	private static presentationCaretMenuGesture: {
		layer: any; part: number; x: number; y: number;
		caret: { x1: number; y1: number; x2: number; y2: number };
	} | null = null;

	private static finishPresentationCaretMenu(): void {
		const press = AndroidSelectionMenu.presentationCaretMenuGesture;
		if (!press) return;
		AndroidSelectionMenu.presentationCaretMenuGesture = null;
		AndroidSelectionMenu.suppressClickUntil = Date.now() + 700;
		const caret = app.file?.textCursor?.rectangle;
		if (!AndroidSelectionMenu.isPresentation() || !AndroidSelectionMenu.isEditMode() ||
			!app.file?.textCursor?.visible || AndroidSelectionMenu.hasVisibleTextSelection() ||
			press.layer !== app.map?._docLayer || press.part !== app.map._docLayer._selectedPart ||
			!caret || caret.x1 !== press.caret.x1 || caret.y1 !== press.caret.y1 ||
			caret.x2 !== press.caret.x2 || caret.y2 !== press.caret.y2) return;
		if (AndroidSelectionMenu.isIOS()) AndroidSelectionMenu.showIOSWriterCaretMenu();
		else AndroidSelectionMenu.showAndroidWriterCaretMenu();
	}

	private static presentationInputContext: { layer: any; part: number; expires: number; collapseRequested?: boolean } | null = null;

	private static isPresentationInputPending(): boolean {
		const input = AndroidSelectionMenu.presentationInputContext;
		return !!input && input.layer === app.map?._docLayer &&
			input.part === app.map._docLayer._selectedPart && Date.now() <= input.expires;
	}

	private static consumePresentationInputSelection(payload: string): boolean {
		if (!AndroidSelectionMenu.isPresentation() || !AndroidSelectionMenu.isPresentationInputPending()) return false;
		if (payload && payload !== 'EMPTY') {
			// Core can select a word while entering shape text. Collapse only
			// this explicit input transaction; the next long press cancels it.
			AndroidSelectionMenu.clearLocalTextSelection();
			const input = AndroidSelectionMenu.presentationInputContext!;
			if (!input.collapseRequested) {
				input.collapseRequested = true;
				AndroidSelectionMenu.sendSelectionUno('.uno:GoLeft');
			}
		} else if (app.file?.textCursor?.visible) AndroidSelectionMenu.onTextCaretUpdate(true);
		return true;
	}

	/** Selected shapes have their own click handler, outside MouseControl. */
	static handlePresentationShapeTap(point: cool.SimplePoint, e: MouseEvent, doubleClick: boolean = false): boolean {
		if (!AndroidSelectionMenu.isMobileApp() || !AndroidSelectionMenu.isPresentation() ||
			!AndroidSelectionMenu.isEditMode()) return false;
		const mouse = app.activeDocument?.mouseControl as any;
		if (!mouse) return false;
		const now = Date.now();
		// A browser dblclick can follow two clicks already handled below.
		if (doubleClick && now - (mouse.__presentationInputEnteredAt || 0) < 350) return true;
		const target = { x: point.x, y: point.y };
		if (doubleClick) mouse.__presentationInputTap = {
			at: now, target, layer: app.map._docLayer, part: app.map._docLayer._selectedPart,
		};
		AndroidSelectionMenu.dispatchPresentationTap(mouse, {
			sendingPosition: point.clone(), buttons: app.LOButtons.left, modifier: MouseControl.readModifier(e),
			dispatch: (count: number) => {
				// Shape points already are document twips. Do not run them through
				// MouseControl's canvas-to-document transform a second time.
				const layer = app.map._docLayer;
				layer._postMouseEvent('buttondown', target.x, target.y, count, 1, MouseControl.readModifier(e));
				layer._postMouseEvent('buttonup', target.x, target.y, count, 1, MouseControl.readModifier(e));
			},
		}, target, AndroidSelectionMenu.isTouchTapEligible());
		return true;
	}

	/** Slides: double tap enters input; only a subsequent long press selects text. */
	private static dispatchPresentationTap(mouse: any, info: any, target: { x: number; y: number } | null, touch: boolean): void {
		const sendClick = (count: number) => typeof info.dispatch === 'function' ? info.dispatch(count) : mouse.sendClick(info, count);
		const now = Date.now();
		const previous = mouse.__presentationInputTap;
		const sameTarget = !!previous && !!target && previous.layer === app.map._docLayer &&
			previous.part === app.map._docLayer._selectedPart && now - previous.at <= 250 &&
			Math.abs(previous.target.x - target.x) <= Math.round(72 * app.pixelsToTwips) &&
			Math.abs(previous.target.y - target.y) <= Math.round(72 * app.pixelsToTwips);
		const selected = AndroidSelectionMenu.hasNonDegenerateSelection();
		const hadCaret = !!app.file?.textCursor?.visible;
		if (selected) {
			// Impress resetselection calls SdrEndTextEdit. Clear local range UI
			// only; the following caret click collapses Core's text selection
			// while retaining text-edit mode.
			AndroidSelectionMenu.resetForNewGesture();
		}
		if (sameTarget && touch && target && AndroidSelectionMenu.isEditMode()) {
			mouse.__presentationInputTap = null;
			mouse.__presentationInputEnteredAt = now;
			AndroidSelectionMenu.cancelGesture();
			AndroidSelectionMenu.beginTextInputRequest(target);
			AndroidSelectionMenu.presentationInputContext = {
				layer: app.map._docLayer, part: app.map._docLayer._selectedPart, expires: now + 1000,
			};
			// Core double-click enters shape text from object mode. Once text
			// already has a caret, a single click positions it without selecting a word.
			sendClick(hadCaret ? 1 : 2);
			AndroidSelectionMenu.resolveTextInputTap();
			return;
		}
		mouse.__presentationInputTap = touch && target ? {
			at: now, target, layer: app.map._docLayer, part: app.map._docLayer._selectedPart,
		} : null;
		// Tapping other text leaves the old range and starts caret input.
		const continueInput = (selected || hadCaret) && touch && !!target && AndroidSelectionMenu.isEditMode();
		if (continueInput && target) {
			AndroidSelectionMenu.cancelGesture();
			AndroidSelectionMenu.beginTextInputRequest(target);
			AndroidSelectionMenu.presentationInputContext = {
				layer: app.map._docLayer, part: app.map._docLayer._selectedPart, expires: now + 1000,
			};
		}
		else AndroidSelectionMenu.cancelTextInputRequest('presentation_single_tap');
		sendClick(1);
		if (continueInput) AndroidSelectionMenu.resolveTextInputTap();
	}

	private static writerEditRequest: any = null;
	static beginWriterEditKeyboard(token: number): void {
		AndroidSelectionMenu.cancelWriterEditKeyboard();
		if (!AndroidSelectionMenu.isAndroid() || !AndroidSelectionMenu.isEditMode() ||
			!AndroidSelectionMenu.isWriterDoc() || !app.map?._docLayer) return;
		const request = { map: app.map, layer: app.map._docLayer, token, timer: 0 };
		AndroidSelectionMenu.writerEditRequest = request;
		request.timer = window.setTimeout(() => AndroidSelectionMenu.cancelWriterEditKeyboard(), 5000);
		if (app.file?.textCursor?.visible) AndroidSelectionMenu.finishWriterEditKeyboard();
		else app.map.sendUnoCommand('.uno:GoToEndOfDoc');
	}
	private static cancelWriterEditKeyboard(): void {
		const request = AndroidSelectionMenu.writerEditRequest;
		if (request) window.clearTimeout(request.timer);
		AndroidSelectionMenu.writerEditRequest = null;
	}
	private static finishWriterEditKeyboard(): void {
		const request = AndroidSelectionMenu.writerEditRequest;
		if (!request || request.map !== app.map || request.layer !== app.map?._docLayer ||
			!AndroidSelectionMenu.isEditMode() || !AndroidSelectionMenu.isWriterDoc() ||
			!app.file?.textCursor?.visible) return;
		AndroidSelectionMenu.cancelWriterEditKeyboard();
		window.postMobileMessage('SHOWWRITEREDITIME ' + request.token);
	}

	private static onTextCaretUpdate(cursorVisible: boolean): void {
		if (cursorVisible) AndroidSelectionMenu.finishWriterEditKeyboard();
		const request = AndroidSelectionMenu.pendingTextInputRequest;
		if (!request) return;
		AndroidSelectionMenu.imeDiag(
			'caret_update visible=' + (cursorVisible ? 1 : 0) +
				' state=' + (app.file?.textCursor?.visible ? 1 : 0) +
				' gen=' + request.generation +
				' resolved=' + (request.tapResolved ? 1 : 0),
		);
		if (
			!app.map ||
			app.map._docLayer !== request.docLayer ||
			!AndroidSelectionMenu.isEditMode()
		) {
			AndroidSelectionMenu.imeDiag('caret_update cancel doc_or_permission gen=' + request.generation);
			AndroidSelectionMenu.cancelTextInputRequest('document_or_permission_changed');
			return;
		}
		if (cursorVisible && app.file && app.file.textCursor && app.file.textCursor.visible) {
			const textCursor = app.file.textCursor;
			const caret = textCursor.rectangle!;
			const caretChanged = !request.startCaret ||
				Math.abs(caret.x1 - request.startCaret.x) > 1 ||
				Math.abs(caret.y1 - request.startCaret.y) > 1;
			if (app.map.getDocType() === 'spreadsheet') {
				const cell = AndroidSelectionMenu.getRequestCalcCell(request);
				if (
					!cell ||
					!cell.containsPoint([caret.x1, caret.y1]) ||
					(request.targetPoint &&
						!cell.containsPoint([request.targetPoint.x, request.targetPoint.y]))
				) {
					AndroidSelectionMenu.imeDiag('caret_reject calc gen=' + request.generation);
					return;
				}
			} else if (AndroidSelectionMenu.isPresentation() && AndroidSelectionMenu.isPresentationInputPending()) {
				// A caret published by Core after this explicit double tap is the
				// input target; its position can be clamped to the shape's text.
			} else if (AndroidSelectionMenu.acceptsCaretAnywhereForWriterTap()) {
				// 编辑态 Word：空文档或正文下方的大片空白被单击时，内核会把插入点
				// 夹到最近的有效位置（空段落 / 文末），甚至保持原位不动，回包位置
				// 因此离点击处很远。这里只要内核确认了插入光标，就按正文输入意图处
				// 理，否则用户只能在插入光标附近或末行才能呼出键盘。
				AndroidSelectionMenu.imeDiag(
					'caret_accept writer_blank_tap gen=' + request.generation +
						' moved=' + (caretChanged ? 1 : 0) +
						' caret=' + Math.round(caret.x1) + ',' + Math.round(caret.y1) +
						' target=' + (request.targetPoint
							? Math.round(request.targetPoint.x) + ',' + Math.round(request.targetPoint.y)
							: '-'),
				);
			} else if (
				request.targetPoint &&
				(!caretChanged && !AndroidSelectionMenu.isCaretAtTarget(caret, request.targetPoint))
			) {
				AndroidSelectionMenu.imeDiag(
					'caret_reject unchanged_far gen=' + request.generation +
						' writer=' + (AndroidSelectionMenu.isWriterDoc() ? 1 : 0),
				);
				return;
			} else if (request.targetPoint && caretChanged) {
				const tolerance = Math.round(72 * app.pixelsToTwips);
				if (
					Math.abs(caret.x1 - request.targetPoint.x) > tolerance ||
					Math.abs(caret.y1 - request.targetPoint.y) > tolerance
				) {
					if (
						!(AndroidSelectionMenu.isIOS() || AndroidSelectionMenu.isAndroid()) ||
						!AndroidSelectionMenu.isWriterDoc() ||
						!AndroidSelectionMenu.isCaretOnTapLine(caret, request.targetPoint)
					) {
					AndroidSelectionMenu.imeDiag(
						'caret_reject geometry gen=' + request.generation +
							' caret=' + Math.round(caret.x1) + ',' + Math.round(caret.y1) +
							' target=' + Math.round(request.targetPoint.x) + ',' + Math.round(request.targetPoint.y),
					);
					return;
					}
				}
			}
			request.caretConfirmed = true;
			AndroidSelectionMenu.maybeShowKeyboardForTextInput(request);
		}
	}

	private static clearKeyboardPreservation(): void {
		AndroidSelectionMenu.preserveKeyboardDuringTouch = false;
		if (AndroidSelectionMenu.preserveKeyboardTimer) {
			window.clearTimeout(AndroidSelectionMenu.preserveKeyboardTimer);
			AndroidSelectionMenu.preserveKeyboardTimer = 0;
		}
	}

	private static releaseKeyboardPreservation(delayMs: number): void {
		if (AndroidSelectionMenu.preserveKeyboardTimer) {
			window.clearTimeout(AndroidSelectionMenu.preserveKeyboardTimer);
		}
		AndroidSelectionMenu.preserveKeyboardTimer = window.setTimeout(() => {
			if (
				AndroidSelectionMenu.preserveKeyboardDuringTouch &&
				AndroidSelectionMenu.isKeyboardOpen() &&
				AndroidSelectionMenu.isEditMode() &&
				AndroidSelectionMenu.hasActiveSelectionForKeyboardPreservation()
			) {
				AndroidSelectionMenu.releaseKeyboardPreservation(500);
			} else {
				AndroidSelectionMenu.clearKeyboardPreservation();
			}
		}, delayMs);
	}

	private static hasActiveSelectionForKeyboardPreservation(): boolean {
		return (
			AndroidSelectionMenu.nativeSelectionDragActive ||
			AndroidSelectionMenu.pendingLongPressSelection ||
			AndroidSelectionMenu.hasVisibleTextSelection() ||
			(!!app.map && app.map.getDocType() === 'spreadsheet' &&
				!!app.calc?.cellCursorVisible) ||
			(typeof GraphicSelection !== 'undefined' &&
				GraphicSelection.hasActiveSelection())
		);
	}

	private static isTouchTapEligible(): boolean {
		return !AndroidSelectionMenu.lastTouchAt ||
			Date.now() - AndroidSelectionMenu.lastTouchAt > 800 ||
			AndroidSelectionMenu.lastTouchWasTap;
	}

	private static installInputGestureHooks(): void {
		if (AndroidSelectionMenu.inputGestureHooksInstalled) {
			return;
		}
		AndroidSelectionMenu.inputGestureHooksInstalled = true;

		const startGesture = (event: Event) => {
			AndroidSelectionMenu.presentationCaretMenuGesture = null;
			AndroidSelectionMenu.cancelWriterEditKeyboard();
			AndroidSelectionMenu.cancelTextInputRequest('new_touch');
			// A new finger-down is distinct from the compatibility click of the
			// previous long press, so it may start a new input gesture.
			AndroidSelectionMenu.suppressClickUntil = 0;
			AndroidSelectionMenu.clearKeyboardPreservation();
			if (
				event.type === 'pointerdown' &&
				(event as PointerEvent).pointerType === 'mouse'
			) {
				AndroidSelectionMenu.lastTouchAt = 0;
				AndroidSelectionMenu.lastTouchPoint = null;
				AndroidSelectionMenu.lastTouchWasTap = false;
				AndroidSelectionMenu.touchGesture = null;
				return;
			}
			AndroidSelectionMenu.lastTouchAt = Date.now();
			AndroidSelectionMenu.lastTouchWasTap = false;

			const target = event.target as HTMLElement | null;
			if (
				!target ||
				target.tagName !== 'CANVAS' ||
				!AndroidSelectionMenu.isSelectionDoc()
			) {
				AndroidSelectionMenu.touchGesture = null;
				return;
			}

			let x: number | null = null;
			let y: number | null = null;
			const touchEvent = event as TouchEvent;
			if (touchEvent.touches && touchEvent.touches.length > 0) {
				x = touchEvent.touches[0].clientX;
				y = touchEvent.touches[0].clientY;
			} else {
				const pointerEvent = event as PointerEvent;
				if (typeof pointerEvent.clientX === 'number') {
					x = pointerEvent.clientX;
					y = pointerEvent.clientY;
				}
			}
			if (x === null || y === null) {
				AndroidSelectionMenu.touchGesture = null;
				return;
			}
			AndroidSelectionMenu.lastTouchPoint = { x, y };
			AndroidSelectionMenu.touchGesture = { x, y, moved: false };
			AndroidSelectionMenu.preserveKeyboardDuringTouch =
				AndroidSelectionMenu.isEditMode() && AndroidSelectionMenu.isKeyboardOpen();
			if (AndroidSelectionMenu.preserveKeyboardDuringTouch) {
				AndroidSelectionMenu.releaseKeyboardPreservation(1600);
			}
		};

		const moveGesture = (event: TouchEvent | PointerEvent) => {
			const gesture = AndroidSelectionMenu.touchGesture;
			if (!gesture) {
				return;
			}
			const touch = (event as TouchEvent).touches?.[0];
			const x = touch ? touch.clientX : (event as PointerEvent).clientX;
			const y = touch ? touch.clientY : (event as PointerEvent).clientY;
			const multiTouch = !!(event as TouchEvent).touches &&
				(event as TouchEvent).touches.length > 1;
			if (
				multiTouch ||
				Math.abs(x - gesture.x) + Math.abs(y - gesture.y) > 12
			) {
				gesture.moved = true;
				AndroidSelectionMenu.lastTouchWasTap = false;
				AndroidSelectionMenu.presentationCaretMenuGesture = null;
				AndroidSelectionMenu.cancelTextInputRequest('scroll_or_zoom_gesture');
				if (
					!AndroidSelectionMenu.nativeSelectionDragActive &&
					!AndroidSelectionMenu.hasActiveSelectionForKeyboardPreservation()
				) {
					AndroidSelectionMenu.clearKeyboardPreservation();
				}
			}
		};

		const endGesture = (cancelled: boolean = false) => {
			if (cancelled) AndroidSelectionMenu.presentationCaretMenuGesture = null;
			else AndroidSelectionMenu.finishPresentationCaretMenu();
			const gesture = AndroidSelectionMenu.touchGesture;
			if (!gesture) {
				return;
			}
			AndroidSelectionMenu.lastTouchAt = Date.now();
			AndroidSelectionMenu.lastTouchWasTap =
				!cancelled && !gesture.moved && !AndroidSelectionMenu.nativeSelectionDragActive;
			AndroidSelectionMenu.touchGesture = null;
			if (
				cancelled ||
				(gesture.moved &&
					!AndroidSelectionMenu.nativeSelectionDragActive &&
					!AndroidSelectionMenu.hasActiveSelectionForKeyboardPreservation())
			) {
				AndroidSelectionMenu.cancelTextInputRequest('touch_cancelled_or_moved');
				AndroidSelectionMenu.clearKeyboardPreservation();
			} else if (AndroidSelectionMenu.preserveKeyboardDuringTouch) {
				AndroidSelectionMenu.releaseKeyboardPreservation(1600);
			}
		};

		document.addEventListener('pointerdown', startGesture, true);
		document.addEventListener('touchstart', startGesture, { capture: true, passive: true });
		document.addEventListener('pointermove', moveGesture, true);
		document.addEventListener('touchmove', moveGesture, { capture: true, passive: true });
		document.addEventListener('pointerup', () => endGesture(), true);
		document.addEventListener('touchend', () => endGesture(), { capture: true, passive: true });
		document.addEventListener('pointercancel', () => endGesture(true), true);
		document.addEventListener('touchcancel', () => endGesture(true), { capture: true, passive: true });
		if (AndroidSelectionMenu.isAndroid()) {
			document.addEventListener('touchcancel', AndroidSelectionMenu.cancelAndroidWriterHandleTouch,
				{ capture: true, passive: true });
		}
		document.addEventListener('visibilitychange', () => {
			if (document.hidden) {
				if (AndroidSelectionMenu.isIOS()) app.sectionContainer?.onTouchCancel?.({ touches: [], changedTouches: [] } as unknown as TouchEvent);
				AndroidSelectionMenu.cancelAndroidWriterHandleTouch();
				AndroidSelectionMenu.cancelTextInputRequest('page_hidden');
				AndroidSelectionMenu.clearKeyboardPreservation();
			}
		});

		if (app.events && typeof app.events.on === 'function') {
			app.events.on(
				'TextCursorVisibility',
				AndroidSelectionMenu.onTextCursorVisibility,
			);
			app.events.on('updatepermission', () => {
				if (!AndroidSelectionMenu.isEditMode()) {
					AndroidSelectionMenu.cancelWriterEditKeyboard();
					AndroidSelectionMenu.cancelTextInputRequest('permission_changed');
					AndroidSelectionMenu.clearKeyboardPreservation();
				}
			});
		}
	}

	private static installTextInputLifecycleHooks(): void {
		if (AndroidSelectionMenu.inputLifecycleHooksInstalled) {
			return;
		}
		const map = app.map;
		if (!map || typeof map.on !== 'function') {
			window.setTimeout(AndroidSelectionMenu.installTextInputLifecycleHooks, 200);
			return;
		}
		AndroidSelectionMenu.inputLifecycleHooksInstalled = true;
		const cancelForDocumentChange = () => {
			AndroidSelectionMenu.cancelWriterEditKeyboard();
			AndroidSelectionMenu.cancelTextInputRequest('document_changed');
			AndroidSelectionMenu.clearKeyboardPreservation();
			AndroidSelectionMenu.touchGesture = null;
		};
		map.on('docloaded', () => {
			cancelForDocumentChange();
			window.setTimeout(AndroidSelectionMenu.installCaretUpdateHook, 0);
		});
		map.on('closeapp', cancelForDocumentChange);
		map.on('zoomstart', cancelForDocumentChange);
		map.on('setpart', () =>
			AndroidSelectionMenu.cancelTextInputRequest('part_changed'),
		);
		AndroidSelectionMenu.installCaretUpdateHook();
	}

	private static installCaretUpdateHook(): void {
		const layer = app.map && app.map._docLayer;
		if (
			!layer ||
			typeof layer._onInvalidateCursorMsg !== 'function' ||
			layer.__androidSelectionImeCursorHookInstalled
		) {
			return;
		}
		const original = layer._onInvalidateCursorMsg;
		layer._onInvalidateCursorMsg = function (textMsg: string) {
			const result = original.call(this, textMsg);
			AndroidSelectionMenu.onTextCaretUpdate(!!app.file?.textCursor?.visible);
			return result;
		};
		layer.__androidSelectionImeCursorHookInstalled = true;
	}

	private static isAndroid(): boolean {
		return typeof window !== 'undefined' && !!(window as any).ThisIsTheAndroidApp;
	}

	private static isIOS(): boolean {
		return typeof window !== 'undefined' && !!(window as any).ThisIsTheiOSApp;
	}

	private static isMobileApp(): boolean {
		return AndroidSelectionMenu.isAndroid() || AndroidSelectionMenu.isIOS();
	}

	/** Read-only Word or PPT. Both show the text menu; AI stays edit-only. */
	private static isPreviewWriterMode(): boolean {
		return (
			!!app.map &&
			typeof app.map.isReadOnlyMode === 'function' &&
			app.map.isReadOnlyMode() &&
			(app.map.getDocType() === 'text' ||
				app.map.getDocType() === 'presentation')
		);
	}

	private static isPresentation(): boolean {
		return !!app.map && app.map.getDocType() === 'presentation';
	}

	private static isWriterDoc(): boolean {
		return !!app.map && app.map.getDocType() === 'text';
	}

	/**
	 * Android / iOS 的 Word、PPT、Excel：长按选中文字，松手后出我们的菜单。
	 * 不要改回内核右键菜单。Draw 不走这条。
	 */
	private static isSelectionDoc(): boolean {
		if (!app.map) {
			return false;
		}
		const docType = app.map.getDocType();
		return (
			docType === 'text' ||
			docType === 'presentation' ||
			docType === 'spreadsheet'
		);
	}

	private static isEditMode(): boolean {
		return (
			!!app.map &&
			typeof app.map.isReadOnlyMode === 'function' &&
			!app.map.isReadOnlyMode()
		);
	}

	/**
	 * 两端都挡住长按右键。画布约 550ms 会先发右键，选字要到约 600ms，
	 * 不挡住的话内核菜单会先弹出来。不要只在手势进行中才挡。
	 */
	private static shouldSuppressContextMenu(): boolean {
		if (AndroidSelectionMenu.isProgrammaticSelectionSuppressed()) {
			return true;
		}
		return AndroidSelectionMenu.isSelectionDoc();
	}

	private static clearLocalTextSelection(): void {
		try {
			if (TextSelections && typeof TextSelections.deactivate === 'function') {
				TextSelections.deactivate();
			}
			if (
				app.activeDocument &&
				app.activeDocument.activeView &&
				typeof app.activeDocument.activeView.clearTextSelection === 'function'
			) {
				app.activeDocument.activeView.clearTextSelection();
			}
		} catch (_e) {
			// Best-effort cleanup only.
		}
	}

	private static consumeIosPinchCancelledTextSelection(payload: string): boolean {
		if (!AndroidSelectionMenu.iosPinchCancelledLongPress) {
			return false;
		}
		AndroidSelectionMenu.clearLocalTextSelection();
		AndroidSelectionMenu.clearTryShowRetry();
		AndroidSelectionMenu.hide();
		if (!payload || payload === 'EMPTY') {
			// resetselection is ordered on the same socket as subsequent selection
			// requests. Its empty acknowledgement closes the suppression window.
			AndroidSelectionMenu.iosPinchCancelledLongPress = false;
		}
		return true;
	}

	/** Reset bridge flags and hide menu (no selecttext end). */
	static cancelGesture(): void {
		AndroidSelectionMenu.presentationCaretMenuGesture = null;
		MobileSelectionMagnifier.hide();
		AndroidSelectionMenu.pendingLongPressSelection = false;
		AndroidSelectionMenu.selectionGestureComplete = false;
		AndroidSelectionMenu.nativeSelectionDragActive = false;
		AndroidSelectionMenu.selectionStartTwips = null;
		AndroidSelectionMenu.selectionStartAcknowledged = false;
		AndroidSelectionMenu.localCharacterSelection = false;
		AndroidSelectionMenu.lastDragSelectionUpdateAt = 0;
		AndroidSelectionMenu.clearTryShowRetry();
		AndroidSelectionMenu.hide();
	}

	private static resetForNewGesture(): void {
		AndroidSelectionMenu.cancelGesture();
		AndroidSelectionMenu.clearLocalTextSelection();
	}

	/** WebView-local touch coords (physical px) → document twips. */
	private static viewPointToDocumentTwips(
		viewX: number,
		viewY: number,
	): { x: number; y: number } | null {
		if (!app.sectionContainer) {
			return null;
		}
		return app.sectionContainer.clientViewPointToDocumentTwips(viewX, viewY);
	}

	/** Tiles-section locale point → document twips (same math as MouseControl). */
	private static sectionPointToDocumentTwips(
		point: cool.SimplePoint,
	): { x: number; y: number } | null {
		if (!app.sectionContainer || !app.activeDocument || !app.map._docLayer) {
			return null;
		}

		let documentPoint = point.clone();
		documentPoint.pX +=
			-app.activeDocument.activeLayout.viewedRectangle.pX1 +
			app.sectionContainer.getDocumentAnchor()[0];
		documentPoint.pY +=
			-app.activeDocument.activeLayout.viewedRectangle.pY1 +
			app.sectionContainer.getDocumentAnchor()[1];
		documentPoint =
			app.activeDocument.activeLayout.canvasToDocumentPoint(documentPoint);

		if (Number.isNaN(documentPoint.x) || Number.isNaN(documentPoint.y)) {
			return null;
		}

		return {
			x: Math.round(documentPoint.x),
			y: Math.round(documentPoint.y),
		};
	}

	/**
	 * Select word at document twips via selecttext start.
	 * Double-tap only. Do NOT send selecttext reset here —
	 * LOK reset collapses the caret to document start.
	 */
	private static selectWordAtTwips(pos: { x: number; y: number }): void {
		AndroidSelectionMenu.lastSelectionStartAt = Date.now();
		AndroidSelectionMenu.selectionStartTwips = { x: pos.x, y: pos.y };
		AndroidSelectionMenu.selectionStartAcknowledged = false;
		AndroidSelectionMenu.localCharacterSelection = false;
		AndroidSelectionMenu.debugLog(
			'word_select twips=' + pos.x + ',' + pos.y,
		);
		app.map._docLayer._postSelectTextEvent('start', pos.x, pos.y);
	}

	/**
	 * Place the caret on the pressed character, step one character left, then
	 * select `localLongPressCharCount` characters. `selecttext start` would
	 * instead select from the previous caret to this point (tablet log:
	 * stationary long-press, dragged=false, chars=10..87).
	 * Goes through the socket directly: sendUnoCommand drops these in preview.
	 */
	private static selectLocalCharactersAtTwips(pos: { x: number; y: number }): void {
		const layer = app.map && app.map._docLayer;
		if (!layer || typeof layer._postMouseEvent !== 'function') {
			AndroidSelectionMenu.cancelGesture();
			return;
		}
		AndroidSelectionMenu.lastSelectionStartAt = Date.now();
		AndroidSelectionMenu.selectionStartTwips = { x: pos.x, y: pos.y };
		AndroidSelectionMenu.selectionStartAcknowledged = false;
		AndroidSelectionMenu.localCharacterSelection = true;
		AndroidSelectionMenu.debugLog(
			'local_select twips=' + pos.x + ',' + pos.y +
				' chars=' + AndroidSelectionMenu.localLongPressCharCount,
		);
		layer._postMouseEvent('buttondown', pos.x, pos.y, 1, 1, 0);
		layer._postMouseEvent('buttonup', pos.x, pos.y, 1, 1, 0);
		AndroidSelectionMenu.sendSelectionUno('.uno:GoLeft');
		for (let i = 0; i < AndroidSelectionMenu.localLongPressCharCount; i++) {
			AndroidSelectionMenu.sendSelectionUno('.uno:CharRightSel');
		}
	}

	private static sendSelectionUno(command: string): void {
		if (!app.socket || typeof app.socket.sendMessage !== 'function') {
			return;
		}
		AndroidSelectionMenu.debugLog('uno ' + command);
		app.socket.sendMessage('uno ' + command);
	}

	private static prepareWordSelectionGesture(): void {
		AndroidSelectionMenu.resetForNewGesture();
		const findBridge = (window as any).AndroidFindReplaceBridge;
		if (
			findBridge &&
			typeof findBridge.clearSuppressSelectionMenu === 'function'
		) {
			findBridge.clearSuppressSelectionMenu();
		}
		AndroidSelectionMenu.pendingLongPressSelection = true;
	}

	/** Long-press: a few characters at the press point; drag still extends the end. */
	static startTextSelectionAt(viewX: number, viewY: number): void {
		const pos = AndroidSelectionMenu.viewPointToDocumentTwips(viewX, viewY);
		if (!pos) {
			AndroidSelectionMenu.cancelGesture();
			return;
		}

		// Slide text lives in a shape. A click selects that shape, and
		// CharRightSel then has no text cursor in preview or edit.
		// selecttext hits the characters under the point.
		if (AndroidSelectionMenu.isPresentation()) {
			AndroidSelectionMenu.selectWordAtTwips(pos);
			return;
		}
		// Word / Excel: click the character, then select two characters there.
		// selecttext start spans from the previous caret.
		if (AndroidSelectionMenu.isAndroid() || AndroidSelectionMenu.isIOS()) {
			AndroidSelectionMenu.selectLocalCharactersAtTwips(pos);
			return;
		}
		AndroidSelectionMenu.selectWordAtTwips(pos);
	}

	/**
	 * Double-tap word select (tiles-section point from MouseControl).
	 * Uses the same selecttext reset+start path as long-press.
	 */
	static onDoubleTapAtSectionPoint(point: cool.SimplePoint): void {
		if (AndroidSelectionMenu.isPresentation()) return;
		if (!AndroidSelectionMenu.isMobileApp() || !AndroidSelectionMenu.isSelectionDoc()) {
			return;
		}

		AndroidSelectionMenu.prepareWordSelectionGesture();
		AndroidSelectionMenu.selectionGestureComplete = true;
		AndroidSelectionMenu.nativeSelectionDragActive = false;

		const pos = AndroidSelectionMenu.sectionPointToDocumentTwips(point);
		if (!pos) {
			AndroidSelectionMenu.cancelGesture();
			return;
		}

		AndroidSelectionMenu.debugLog(
			'double_tap word_select at ' + pos.x + ',' + pos.y,
		);
		AndroidSelectionMenu.selectWordAtTwips(pos);
		AndroidSelectionMenu.scheduleTryShowAfterGesture();
	}

	private static isZeroWidthTwips(
		start: { x: number; y: number },
		end: { x: number; y: number },
	): boolean {
		return (
			Math.abs(end.x - start.x) < AndroidSelectionMenu.minSelectionSpanTwips &&
			Math.abs(end.y - start.y) < AndroidSelectionMenu.minSelectionSpanTwips
		);
	}

	private static hasNonDegenerateSelection(): boolean {
		if (!TextSelections || !TextSelections.isActive()) {
			return false;
		}
		const startRect = TextSelections.getStartRectangle();
		const endRect = TextSelections.getEndRectangle();
		if (!startRect || !endRect) {
			return false;
		}
		const left = Math.min(startRect.pX1, endRect.pX1, startRect.pX2, endRect.pX2);
		const right = Math.max(startRect.pX1, endRect.pX1, startRect.pX2, endRect.pX2);
		const top = Math.min(startRect.pY1, endRect.pY1, startRect.pY2, endRect.pY2);
		const bottom = Math.max(startRect.pY1, endRect.pY1, startRect.pY2, endRect.pY2);
		// pX/pY are core pixels. A single Impress character can be much smaller than 80 px.
		const minSpan = AndroidSelectionMenu.isAndroid() ||
			(AndroidSelectionMenu.isIOS() && AndroidSelectionMenu.isPresentation())
			? AndroidSelectionMenu.minSelectionSpanTwips / app.pixelsToTwips
			: AndroidSelectionMenu.minSelectionSpanTwips;
		return right - left >= minSpan || bottom - top >= minSpan;
	}

	static updateTextSelectionEndAt(
		viewX: number,
		viewY: number,
		force: boolean = false,
	): void {
		const caretPress = AndroidSelectionMenu.presentationCaretMenuGesture;
		if (caretPress) {
			if (Math.abs(viewX - caretPress.x) + Math.abs(viewY - caretPress.y) > 12 * (app.dpiScale || 1))
				AndroidSelectionMenu.presentationCaretMenuGesture = null;
			return;
		}
		if (!AndroidSelectionMenu.nativeSelectionDragActive) {
			return;
		}
		// Do not extend before core has processed `selecttext start`; otherwise
		// `end` may anchor from the old caret (often document start).
		if (!AndroidSelectionMenu.selectionStartAcknowledged) {
			if (!force) {
				return;
			}
			// Local long-press already queued a caret click plus character
			// steps. selecttext start here selects from the old caret.
			if (AndroidSelectionMenu.localCharacterSelection) {
				return;
			}
			const anchor = AndroidSelectionMenu.selectionStartTwips;
			if (!anchor) {
				return;
			}
			app.map._docLayer._postSelectTextEvent('start', anchor.x, anchor.y);
		}
		if (!AndroidSelectionMenu.isSelectionDoc()) {
			AndroidSelectionMenu.cancelGesture();
			return;
		}
		const now = Date.now();
		if (
			!force &&
			now - AndroidSelectionMenu.lastDragSelectionUpdateAt <
				AndroidSelectionMenu.dragSelectionThrottleMs
		) {
			return;
		}
		const pos = AndroidSelectionMenu.viewPointToDocumentTwips(viewX, viewY);
		if (!pos) {
			return;
		}
		// Never send `selecttext end` at (or near) the start anchor: core collapses
		// the word selection created by `selecttext start` to EMPTY (log evidence:
		// start->rects then same-point end->EMPTY), which is the "selection flashes
		// then disappears" bug. Only extend once the finger really moved.
		const start = AndroidSelectionMenu.selectionStartTwips;
		if (
			start !== null &&
			Math.abs(pos.x - start.x) < AndroidSelectionMenu.minSelectionSpanTwips &&
			Math.abs(pos.y - start.y) < AndroidSelectionMenu.minSelectionSpanTwips
		) {
			return;
		}
		AndroidSelectionMenu.lastDragSelectionUpdateAt = now;
		app.map._docLayer._postSelectTextEvent('end', pos.x, pos.y);
	}

	/** Finger up: finalize selecttext end; menu only after gesture complete + textselection:. */
	static finishTextSelectionDrag(viewX?: number, viewY?: number): void {
		if (AndroidSelectionMenu.presentationCaretMenuGesture) {
			if (typeof viewX === 'number' && typeof viewY === 'number')
				AndroidSelectionMenu.updateTextSelectionEndAt(viewX, viewY);
			AndroidSelectionMenu.finishPresentationCaretMenu();
			return;
		}
		if (!AndroidSelectionMenu.nativeSelectionDragActive) {
			return;
		}
		let endTwips: { x: number; y: number } | null = null;
		if (typeof viewX === 'number' && typeof viewY === 'number') {
			endTwips = AndroidSelectionMenu.viewPointToDocumentTwips(viewX, viewY);
			if (endTwips) {
				const start = AndroidSelectionMenu.selectionStartTwips;
				const dragged =
					start === null ||
					Math.abs(endTwips.x - start.x) >=
						AndroidSelectionMenu.minSelectionSpanTwips ||
					Math.abs(endTwips.y - start.y) >=
						AndroidSelectionMenu.minSelectionSpanTwips;
				if (dragged) {
					AndroidSelectionMenu.updateTextSelectionEndAt(viewX, viewY, true);
				}
				// Stationary long-press already selected the characters at the
				// anchor. Do not re-send `end` at the same point — it can make
				// core collapse the selection to a caret.
				AndroidSelectionMenu.debugLog(
					'finish start=' + (start ? start.x + ',' + start.y : 'null') +
						' end=' + endTwips.x + ',' + endTwips.y +
						' dragged=' + dragged);
			}
		}

		AndroidSelectionMenu.nativeSelectionDragActive = false;
		AndroidSelectionMenu.selectionGestureComplete = true;
		if (AndroidSelectionMenu.preserveKeyboardDuringTouch) {
			AndroidSelectionMenu.releaseKeyboardPreservation(1200);
		}

		// Calc has no text range for a selected cell. Show the compact cell
		// menu on finger-up, the same moment Writer/Impress show theirs.
		// Leaving this to the text-selection retry lets an EMPTY textselection
		// cancel the gesture before the menu appears.
		// A selected graphic keeps the graphic menu; the cell menu would cover it.
		if (app.map && app.map.getDocType() === 'spreadsheet') {
			AndroidSelectionMenu.pendingLongPressSelection = false;
			const graphicSelected =
				typeof GraphicSelection !== 'undefined' &&
				GraphicSelection.hasActiveSelection();
			if (!graphicSelected) {
				AndroidSelectionMenu.showCalcMenuAtPress();
			}
			return;
		}

		// Long-press word select often has identical start/end twips; wait for
		// textselection: instead of cancelling here. onEmptyTextSelection handles
		// genuine zero-width failures.
		AndroidSelectionMenu.scheduleTryShowAfterGesture();
		if (AndroidSelectionMenu.isAndroid() && AndroidSelectionMenu.isWriterDoc() &&
			AndroidSelectionMenu.isEditMode() && endTwips && AndroidSelectionMenu.selectionStartTwips &&
			Math.abs(endTwips.x - AndroidSelectionMenu.selectionStartTwips.x) < AndroidSelectionMenu.minSelectionSpanTwips &&
			Math.abs(endTwips.y - AndroidSelectionMenu.selectionStartTwips.y) < AndroidSelectionMenu.minSelectionSpanTwips) {
			const layer = app.map._docLayer;
			window.clearTimeout(AndroidSelectionMenu.androidWriterCaretMenuTimer);
			AndroidSelectionMenu.androidWriterCaretMenuTimer = window.setTimeout(() => {
				AndroidSelectionMenu.androidWriterCaretMenuTimer = 0;
				if (app.map?._docLayer === layer && !AndroidSelectionMenu.nativeSelectionDragActive)
					AndroidSelectionMenu.showAndroidWriterCaretMenu();
			}, 320);
		}
	}

	/**
	 * 长按入口。Android 由原生手势调用，iOS 由 installIosLongPress 调用。
	 * 先关掉内核菜单，再选中按下位置的文字；菜单等松手后再出。
	 */
	static hasSelectedGraphic(): boolean {
		return typeof GraphicSelection !== 'undefined' && !!GraphicSelection.hasActiveSelection();
	}

	static onLongPressAt(viewX: number, viewY: number): void {
		if (AndroidSelectionMenu.isIOS() && app.map?.getDocType() === 'spreadsheet') return;
		if (AndroidSelectionMenu.isPresentation() &&
			(!AndroidSelectionMenu.isEditMode() || !app.file?.textCursor?.visible)) return;
		if (!AndroidSelectionMenu.isMobileApp() || !AndroidSelectionMenu.isSelectionDoc()) {
			return;
		}
		if (AndroidSelectionMenu.isPresentation()) {
			const scale = app.dpiScale || 1;
			const hit = AndroidSelectionMenu.iosWriterCaretHitAtClient(viewX / scale, viewY / scale, true);
			if (hit) {
				AndroidSelectionMenu.cancelTextInputRequest('presentation_caret_menu');
				AndroidSelectionMenu.cancelGesture();
				AndroidSelectionMenu.presentationCaretMenuGesture = {
					layer: hit.docLayer, part: hit.docLayer._selectedPart, x: viewX, y: viewY,
					caret: { x1: hit.caret.x1, y1: hit.caret.y1, x2: hit.caret.x2, y2: hit.caret.y2 },
				};
				AndroidSelectionMenu.suppressClickUntil = Date.now() + 700;
				AndroidSelectionMenu.preserveKeyboardDuringTouch = AndroidSelectionMenu.isKeyboardOpen();
				return;
			}
		}
		AndroidSelectionMenu.cancelTextInputRequest('long_press');
		if (AndroidSelectionMenu.isKeyboardOpen() && AndroidSelectionMenu.isEditMode()) {
			AndroidSelectionMenu.preserveKeyboardDuringTouch = true;
			AndroidSelectionMenu.releaseKeyboardPreservation(1800);
		}

		// An already-selected image or chart keeps the graphic menu.
		// A slide's text is also a shape: long-press must still select that
		// text. An empty textselection falls back to the graphic menu.
		if (
			!AndroidSelectionMenu.isPresentation() &&
			typeof GraphicSelection !== 'undefined' &&
			GraphicSelection.hasActiveSelection()
		) {
			GraphicSelection.updateGraphicSelection();
			return;
		}

		if (app.map && typeof app.map.fire === 'function') {
			app.map.fire('closemobilewizard');
		}
		AndroidSelectionMenu.prepareWordSelectionGesture();
		AndroidSelectionMenu.markNativeLongPress();
		AndroidSelectionMenu.selectionGestureComplete = false;
		AndroidSelectionMenu.nativeSelectionDragActive = true;
		AndroidSelectionMenu.lastDragSelectionUpdateAt = 0;
		AndroidSelectionMenu.suppressClickUntil = Date.now() + 700;
		AndroidSelectionMenu.startTextSelectionAt(viewX, viewY);
		AndroidSelectionMenu.updateAndroidSelectionMagnifierAt(viewX, viewY, true);
	}

	/**
	 * Show menu anchored above the current text selection.
	 * Only when TextSelections is active with a non-degenerate range.
	 */
	static tryShow(): void {
		if (AndroidSelectionMenu.isProgrammaticSelectionSuppressed()) {
			return;
		}
		if (AndroidSelectionMenu.isIOS()) {
			AndroidSelectionMenu.tryShowIOS();
			return;
		}
		if (!AndroidSelectionMenu.isAndroid() || typeof window.postMobileMessage !== 'function') {
			return;
		}
		if (!app.map || typeof app.map.isReadOnlyMode !== 'function') {
			return;
		}
		// Writer and Impress use the text selection menu. Calc uses the compact bar.
		if (!AndroidSelectionMenu.isSelectionDoc()) {
			return;
		}
		if (!AndroidSelectionMenu.hasNonDegenerateSelection()) {
			return;
		}
		// Excel 选中文字后出紧凑条（复制/剪切/粘贴/清除/翻译），不要出文字菜单。
		if (app.map.getDocType() === 'spreadsheet') {
			const calcMenu = (window as any).AndroidCalcCellMenu;
			if (calcMenu && typeof calcMenu.showAfterSelection === 'function') {
				calcMenu.showAfterSelection();
			}
			AndroidSelectionMenu.pendingLongPressSelection = false;
			AndroidSelectionMenu.selectionStartTwips = null;
			return;
		}

		const startRect = TextSelections.getStartRectangle();
		const endRect = TextSelections.getEndRectangle();
		if (!startRect || !endRect || !app.sectionContainer) {
			return;
		}

		const topViewY = Math.min(
			startRect.v1Y,
			startRect.v2Y,
			endRect.v1Y,
			endRect.v2Y,
		);
		const leftViewX = Math.min(
			startRect.v1X,
			startRect.v3X,
			endRect.v1X,
			endRect.v3X,
		);
		const rightViewX = Math.max(
			startRect.v2X,
			startRect.v4X,
			endRect.v2X,
			endRect.v4X,
		);
		const centerViewX = (leftViewX + rightViewX) / 2;
		const bottomViewY = Math.max(
			startRect.v3Y,
			startRect.v4Y,
			endRect.v3Y,
			endRect.v4Y,
		);
		const canvasRect = app.sectionContainer.getCanvasBoundingClientRect();
		const scale = app.dpiScale || 1;
		const cssX = Math.round(centerViewX / scale) + canvasRect.x;
		const cssY = Math.round(topViewY / scale) + canvasRect.y;
		const cssBottomY = Math.round(bottomViewY / scale) + canvasRect.y;
		const anchor = AndroidSelectionMenu.clampAnchorInCss(cssX, cssY, cssBottomY);

		window.postMobileMessage(
			'SELECTIONMENU show ' +
				Math.round(anchor.x * scale) +
				' ' +
				Math.round(anchor.y * scale) +
				' ' +
				Math.round(anchor.bottomY * scale),
		);
		AndroidSelectionMenu.pendingLongPressSelection = false;
		AndroidSelectionMenu.selectionStartTwips = null;
	}

	/** iOS: broadcast the selection to the DOM menu instead of a native popup. */
	private static tryShowIOS(): void {
		if (AndroidSelectionMenu.isProgrammaticSelectionSuppressed()) {
			return;
		}
		if (
			!app.map ||
			!AndroidSelectionMenu.isSelectionDoc() ||
			!AndroidSelectionMenu.hasNonDegenerateSelection()
		) {
			return;
		}
		const startRect = TextSelections.getStartRectangle();
		const endRect = TextSelections.getEndRectangle();
		if (!startRect || !endRect || !app.sectionContainer) {
			return;
		}
		const topViewY = Math.min(startRect.v1Y, startRect.v2Y, endRect.v1Y, endRect.v2Y);
		const leftViewX = Math.min(startRect.v1X, startRect.v3X, endRect.v1X, endRect.v3X);
		const rightViewX = Math.max(startRect.v2X, startRect.v4X, endRect.v2X, endRect.v4X);
		const bottomViewY = Math.max(startRect.v3Y, startRect.v4Y, endRect.v3Y, endRect.v4Y);
		const canvasRect = app.sectionContainer.getCanvasBoundingClientRect();
		const fromHandles = MobileSelectionEvents.computeAnchorCss({
			topViewY,
			leftViewX,
			rightViewX,
			bottomViewY,
			canvasX: canvasRect.x,
			canvasY: canvasRect.y,
			scale: app.dpiScale || 1,
		});
		const anchor = AndroidSelectionMenu.resolveIosTextAnchor(fromHandles);
		if (!anchor) {
			return;
		}
		const clamped = AndroidSelectionMenu.clampIosAnchor(
			anchor.anchorX,
			anchor.anchorY,
			anchor.anchorBottomY,
		);
		const docLayer = app.map?._docLayer;
		const text =
			docLayer && typeof docLayer._selectedTextContent === 'string'
				? docLayer._selectedTextContent
				: '';
		const mode =
			app.map.getDocType() === 'spreadsheet' ? 'calc' : 'text';
		MobileSelectionEvents.broadcastShow(
			{ anchorX: clamped.x, anchorY: clamped.y, anchorBottomY: clamped.bottomY },
			text,
			mode,
			true,
		);
		AndroidSelectionMenu.pendingLongPressSelection = false;
		AndroidSelectionMenu.selectionStartTwips = null;
	}

	/**
	 * Prefer the painted text-selection section. Start/end handle rects in edit
	 * mode can collapse to the canvas origin while the highlight is elsewhere.
	 */
	private static resolveIosTextAnchor(fromHandles: {
		anchorX: number;
		anchorY: number;
		anchorBottomY: number;
	} | null): { anchorX: number; anchorY: number; anchorBottomY: number } | null {
		const fromSection = AndroidSelectionMenu.iosTextSelectionSectionAnchor();
		let anchor =
			fromSection && !AndroidSelectionMenu.iosAnchorCollapsed(fromSection.anchorX, fromSection.anchorY)
				? fromSection
				: fromHandles;
		if (
			anchor &&
			AndroidSelectionMenu.iosAnchorCollapsed(anchor.anchorX, anchor.anchorY)
		) {
			const gesture = AndroidSelectionMenu.lastIosGestureCss;
			if (
				gesture &&
				!AndroidSelectionMenu.iosAnchorCollapsed(gesture.x, gesture.y)
			) {
				anchor = {
					anchorX: gesture.x,
					anchorY: gesture.y,
					anchorBottomY: gesture.y + 18,
				};
			}
		}
		return anchor;
	}

	private static iosTextSelectionSectionAnchor(): {
		anchorX: number;
		anchorY: number;
		anchorBottomY: number;
	} | null {
		const view = app.activeDocument && app.activeDocument.activeView;
		const section = view && view.selectionSection;
		if (!section || !section.isSectionShown() || !section.myTopLeft || !section.size) {
			return null;
		}
		if (section.size[0] < 1 || section.size[1] < 1 || !app.sectionContainer) {
			return null;
		}
		const canvasRect = app.sectionContainer.getCanvasBoundingClientRect();
		const scale = app.dpiScale || 1;
		const left = section.myTopLeft[0] / scale + canvasRect.x;
		const top = section.myTopLeft[1] / scale + canvasRect.y;
		const right = (section.myTopLeft[0] + section.size[0]) / scale + canvasRect.x;
		const bottom = (section.myTopLeft[1] + section.size[1]) / scale + canvasRect.y;
		if (![left, top, right, bottom].every((value) => Number.isFinite(value))) {
			return null;
		}
		return {
			anchorX: (left + right) / 2,
			anchorY: top,
			anchorBottomY: bottom,
		};
	}

	private static iosAnchorCollapsed(x: number, y: number): boolean {
		if (!Number.isFinite(x) || !Number.isFinite(y)) {
			return true;
		}
		const canvas = document.getElementById('canvas-container');
		const rect = canvas
			? canvas.getBoundingClientRect()
			: app.sectionContainer
				? app.sectionContainer.getCanvasBoundingClientRect()
				: null;
		if (!rect || rect.width < 8 || rect.height < 8) {
			return x < 24 && y < 24;
		}
		return Math.abs(x - rect.left) < 24 && Math.abs(y - rect.top) < 24;
	}

	/** Skip clamping when the canvas box is empty — that pins every anchor to 8,8. */
	private static clampIosAnchor(
		x: number,
		y: number,
		bottomY: number,
	): { x: number; y: number; bottomY: number } {
		const canvas = document.getElementById('canvas-container');
		const rect = canvas ? canvas.getBoundingClientRect() : null;
		if (!rect || rect.width < 8 || rect.height < 8) {
			return {
				x: Math.round(x),
				y: Math.round(y),
				bottomY: Math.round(bottomY),
			};
		}
		return AndroidSelectionMenu.clampAnchorInCss(x, y, bottomY);
	}

	private static clampAnchorInCss(
		x: number,
		y: number,
		bottomY: number,
	): { x: number; y: number; bottomY: number } {
		const canvas = document.getElementById('canvas-container');
		if (!canvas) {
			return { x, y, bottomY };
		}
		const rect = canvas.getBoundingClientRect();
		const margin = 8;
		const clampY = (value: number) =>
			Math.round(
				Math.max(rect.top + margin, Math.min(value, rect.bottom - margin)),
			);
		return {
			x: Math.round(
				Math.max(rect.left + margin, Math.min(x, rect.right - margin)),
			),
			y: clampY(y),
			bottomY: clampY(bottomY),
		};
	}

	private static clampAnchorToCanvas(x: number, y: number): { x: number; y: number } {
		const canvas = document.getElementById('canvas-container');
		if (!canvas) {
			return { x, y };
		}
		const rect = canvas.getBoundingClientRect();
		const margin = 8;
		const scale = app.dpiScale || 1;
		return {
			x: Math.round(
				Math.max(
					rect.left * scale + margin,
					Math.min(x, rect.right * scale - margin),
				),
			),
			y: Math.round(
				Math.max(
					rect.top * scale + margin,
					Math.min(y, rect.bottom * scale - margin),
				),
			),
		};
	}

	private static clearTryShowRetry(): void {
		if (AndroidSelectionMenu.tryShowRetryTimer) {
			window.clearTimeout(AndroidSelectionMenu.tryShowRetryTimer);
			AndroidSelectionMenu.tryShowRetryTimer = 0;
		}
	}

	private static scheduleTryShowAfterGesture(): void {
		if (
			AndroidSelectionMenu.isProgrammaticSelectionSuppressed() ||
			!AndroidSelectionMenu.pendingLongPressSelection ||
			!AndroidSelectionMenu.selectionGestureComplete ||
			AndroidSelectionMenu.nativeSelectionDragActive
		) {
			return;
		}
		AndroidSelectionMenu.clearTryShowRetry();
		let attempts = 0;
		const tick = (): void => {
			AndroidSelectionMenu.tryShowRetryTimer = 0;
			if (
				!AndroidSelectionMenu.pendingLongPressSelection ||
				!AndroidSelectionMenu.selectionGestureComplete ||
				AndroidSelectionMenu.nativeSelectionDragActive
			) {
				return;
			}
			if (AndroidSelectionMenu.hasNonDegenerateSelection()) {
				AndroidSelectionMenu.tryShow();
				return;
			}
			attempts++;
			if (attempts < AndroidSelectionMenu.tryShowMaxRetries) {
				AndroidSelectionMenu.tryShowRetryTimer = window.setTimeout(
					tick,
					AndroidSelectionMenu.tryShowRetryDelayMs,
				);
				return;
			}
			if (app.map && app.map.getDocType() === 'spreadsheet') {
				AndroidSelectionMenu.showCalcMenuAtPress();
			}
		};
		AndroidSelectionMenu.tryShowRetryTimer = window.setTimeout(tick, 50);
	}

	/** Excel 单元格里没有可选文字：沿用当前单元格光标，松手后出同一条紧凑菜单。 */
	private static showCalcMenuAtPress(): void {
		const cursorVisible = !!(
			app.calc &&
			app.calc.cellCursorVisible &&
			app.calc.cellCursorRectangle
		);
		// A second click on the cell that is already selected enters in-cell
		// edit and the keyboard then dismisses the menu. Only move the cursor
		// when there is no cell to anchor on.
		if (!cursorVisible) {
			const pos = AndroidSelectionMenu.selectionStartTwips;
			const layer = app.map && app.map._docLayer;
			if (pos && layer && typeof layer._postMouseEvent === 'function') {
				layer._postMouseEvent('buttondown', pos.x, pos.y, 1, 1, 0);
				layer._postMouseEvent('buttonup', pos.x, pos.y, 1, 1, 0);
			}
		}
		const menu = (window as any).AndroidCalcCellMenu;
		if (menu && typeof menu.showAfterSelection === 'function') {
			window.setTimeout(() => menu.showAfterSelection(), cursorVisible ? 0 : 80);
		}
	}

	/** Show menu when core reports a selection without our long-press gesture flags. */
	private static scheduleTryShowFromCoreSelection(): void {
		if (
			AndroidSelectionMenu.isProgrammaticSelectionSuppressed() ||
			AndroidSelectionMenu.writerSelectionHandleTouchActive
		) {
			return;
		}
		AndroidSelectionMenu.clearTryShowRetry();
		let attempts = 0;
		const tick = (): void => {
			AndroidSelectionMenu.tryShowRetryTimer = 0;
			if (AndroidSelectionMenu.hasNonDegenerateSelection()) {
				AndroidSelectionMenu.tryShow();
				return;
			}
			attempts++;
			if (attempts < AndroidSelectionMenu.tryShowMaxRetries) {
				AndroidSelectionMenu.tryShowRetryTimer = window.setTimeout(
					tick,
					AndroidSelectionMenu.tryShowRetryDelayMs,
				);
			}
		};
		AndroidSelectionMenu.tryShowRetryTimer = window.setTimeout(tick, 50);
	}

	/** Called synchronously by a Writer selection handle before its drag begins. */
	static beginIOSWriterHandleTouch(): void {
		if (!AndroidSelectionMenu.isIOS() || !AndroidSelectionMenu.isWriterDoc()) {
			return;
		}
		AndroidSelectionMenu.writerSelectionHandleTouchActive = true;
		AndroidSelectionMenu.clearTryShowRetry();
		AndroidSelectionMenu.cancelIOSLongPressForHandle();
		AndroidSelectionMenu.hide();
	}

	static cancelIOSLongPressForHandle(): void {
		AndroidSelectionMenu.clearIosLongPressForHandle?.();
	}

	/** Release only the handle-ownership guard; callers keep the existing range. */
	static endIOSWriterHandleTouch(): void {
		if (!AndroidSelectionMenu.writerSelectionHandleTouchActive) {
			return;
		}
		AndroidSelectionMenu.writerSelectionHandleTouchActive = false;
		AndroidSelectionMenu.scheduleTryShowFromCoreSelection();
	}

	/** Android native hit-testing takes ownership before this DOM touch handler runs. */
	static beginAndroidWriterHandleTouch(): void {
		if (!AndroidSelectionMenu.isAndroid() || !AndroidSelectionMenu.isWriterDoc()) {
			return;
		}
		AndroidSelectionMenu.writerSelectionHandleTouchActive = true;
		AndroidSelectionMenu.clearTryShowRetry();
		AndroidSelectionMenu.hide();
	}

	static endAndroidWriterHandleTouch(): void {
		if (!AndroidSelectionMenu.writerSelectionHandleTouchActive) {
			return;
		}
		AndroidSelectionMenu.writerSelectionHandleTouchActive = false;
		AndroidSelectionMenu.scheduleTryShowFromCoreSelection();
	}

	static cancelAndroidWriterHandleTouch(): void {
		if (!AndroidSelectionMenu.writerSelectionHandleTouchActive) {
			return;
		}
		MobileSelectionMagnifier.hide();
		AndroidSelectionMenu.endAndroidWriterHandleTouch();
		const mouseControl = app.sectionContainer?.getSectionWithName(
			app.CSections.MouseControl.name,
		) as MouseControl | undefined;
		mouseControl?.cancelWriterSelectionHandleTouch();
	}

	/** Native-origin long-press callbacks use WebView physical pixels. */
	static updateAndroidSelectionMagnifierAt(viewX: number, viewY: number, start: boolean = false): void {
		if (!AndroidSelectionMenu.isAndroid() || !AndroidSelectionMenu.isWriterDoc()) {
			return;
		}
		const bridge = (window as any).COOLMessageHandler;
		if (bridge && typeof bridge.hasNativeSelectionMagnifier === 'function' &&
			bridge.hasNativeSelectionMagnifier()) {
			return;
		}
		const scale = window.devicePixelRatio || 1;
		if (start) {
			MobileSelectionMagnifier.startAt(viewX / scale, viewY / scale);
		} else {
			MobileSelectionMagnifier.updateAt(viewX / scale, viewY / scale);
		}
	}

	private static shouldUseGestureTryShow(): boolean {
		return (
			AndroidSelectionMenu.pendingLongPressSelection &&
			AndroidSelectionMenu.selectionGestureComplete &&
			!AndroidSelectionMenu.nativeSelectionDragActive
		);
	}

	private static onEmptyTextSelection(): void {
		if (AndroidSelectionMenu.isProgrammaticSelectionSuppressed()) {
			if (!AndroidSelectionMenu.nativeSelectionDragActive) {
				MobileSelectionMagnifier.hide();
			}
			AndroidSelectionMenu.hide();
			return;
		}
		if (AndroidSelectionMenu.nativeSelectionDragActive) {
			return;
		}
		const now = Date.now();
		if (
			AndroidSelectionMenu.pendingLongPressSelection &&
			!AndroidSelectionMenu.selectionGestureComplete &&
			now - AndroidSelectionMenu.lastSelectionStartAt <
				AndroidSelectionMenu.ignoreEmptyAfterStartMs
		) {
			return;
		}
		MobileSelectionMagnifier.hide();
		if (AndroidSelectionMenu.pendingLongPressSelection) {
			// Long-press on a picture still has a shape and no text range.
			if (
				AndroidSelectionMenu.isPresentation() &&
				AndroidSelectionMenu.selectionGestureComplete &&
				typeof GraphicSelection !== 'undefined' &&
				GraphicSelection.hasActiveSelection()
			) {
				AndroidSelectionMenu.pendingLongPressSelection = false;
				AndroidSelectionMenu.nativeSelectionDragActive = false;
				GraphicSelection.updateGraphicSelection();
				return;
			}
			AndroidSelectionMenu.cancelGesture();
			AndroidSelectionMenu.clearLocalTextSelection();
		}
	}

	/** Install Android-only hooks without modifying upstream canvas/tile sources. */
	static install(): void {
		if (!AndroidSelectionMenu.isMobileApp() || AndroidSelectionMenu.hooksInstalled) {
			return;
		}
		AndroidSelectionMenu.hooksInstalled = true;
		AndroidSelectionMenu.installInputGestureHooks();
		if (AndroidSelectionMenu.isAndroid()) {
			AndroidSelectionMenu.installAndroidWriterTapHooks();
		}
		if (AndroidSelectionMenu.isIOS()) {
			AndroidSelectionMenu.installIOSLongPressCaretMenuHook();
		}

		document.addEventListener(
			'contextmenu',
			(e: Event) => {
				if (AndroidSelectionMenu.shouldSuppressContextMenu()) {
					e.preventDefault();
					e.stopPropagation();
				}
			},
			true,
		);

		const installMouseControlHook = () => {
			if (typeof MouseControl === 'undefined') {
				window.setTimeout(installMouseControlHook, 200);
				return;
			}

			const originalOnContextMenu = MouseControl.prototype.onContextMenu;
			MouseControl.prototype.onContextMenu = function (
				point: cool.SimplePoint,
				e: MouseEvent,
			): void {
			if (
				AndroidSelectionMenu.isMobileApp() &&
				AndroidSelectionMenu.shouldSuppressContextMenu()
			) {
				e.preventDefault();
				e.stopPropagation();
				if (app.map && typeof app.map.fire === 'function') {
					app.map.fire('closemobilewizard');
				}
				return;
			}
				return originalOnContextMenu.call(this, point, e);
			};

			const originalOnClick = MouseControl.prototype.onClick;
			MouseControl.prototype.onClick = function (
				point: cool.SimplePoint,
				e: MouseEvent,
			): void {
				AndroidSelectionMenu.imeDiag(
					'click_entry mobile=' + (AndroidSelectionMenu.isMobileApp() ? 1 : 0) +
						' seldoc=' + (AndroidSelectionMenu.isSelectionDoc() ? 1 : 0) +
						' doc=' + (app.map ? app.map.getDocType() : '-'),
				);
				if (
					!AndroidSelectionMenu.isMobileApp() ||
					!app.map ||
					!AndroidSelectionMenu.isSelectionDoc()
				) {
					return originalOnClick.call(this, point, e);
				}

				// An annotation's first touch opens its info card. Do not let its
				// compatibility click move the caret or request the keyboard.
				if (AndroidSelectionMenu.shouldSuppressWriterCommentClick(e)) {
					AndroidSelectionMenu.imeDiag('click_skip writer_comment');
					return;
				}

				const isCalcEdit =
					app.map.isEditMode() &&
					app.map._docLayer &&
					app.map._docLayer._docType === 'spreadsheet';
				if (
					isCalcEdit &&
					typeof (window as any).AndroidCalcTap?.shouldIgnoreWebClick === 'function' &&
					(window as any).AndroidCalcTap.shouldIgnoreWebClick(e)
				) {
					// Mobile Calc touch input is dispatched once by the native/iOS touch
					// bridge. Suppress its synthetic browser click before it reaches Core.
					AndroidSelectionMenu.imeDiag('click_skip calc_bridge');
					return;
				}

				if (Date.now() < AndroidSelectionMenu.suppressClickUntil) {
					AndroidSelectionMenu.imeDiag('click_skip suppressed');
					return;
				}

				app.map.fire('closepopups');
				app.map.fire('editorgotfocus');

				(<any>this).refreshPosition(point);
				this.clickCount++;
				let inputRequestForTap = false;

				if (!(<any>window).mode.isDesktop()) {
					if (!isCalcEdit) {
						app.map.fire('closemobilewizard');
					}
				}

				let buttons = app.LOButtons.left;
				let modifier = MouseControl.readModifier(e);
				const sendingPosition = this.currentPosition.clone();

				if (window.L.Browser.mac) {
					if (
						modifier == app.UNOModifier.CTRL &&
						buttons == app.LOButtons.left
					) {
						modifier = 0;
						buttons = app.LOButtons.right;
					}
				}

				const clickInfo = {
					sendingPosition: sendingPosition,
					buttons: buttons,
					modifier: modifier,
				};
				const isPresentation = app.map.getDocType() === 'presentation';
				const isTouchTap = AndroidSelectionMenu.isTouchTapEligible();
				const textTarget = AndroidSelectionMenu.sectionPointToDocumentTwips(clickInfo.sendingPosition);
				AndroidSelectionMenu.imeDiag(
					'click doc=' + app.map.getDocType() +
						' touchTap=' + (isTouchTap ? 1 : 0) +
						' target=' + (textTarget
							? Math.round(textTarget.x) + ',' + Math.round(textTarget.y) : 'null') +
						' clickTimer=' + (this.clickTimer ? 1 : 0),
				);
				if (isPresentation) {
					this.clickCount = 0;
					AndroidSelectionMenu.dispatchPresentationTap(this, clickInfo, textTarget, isTouchTap);
					return;
				}
				if (this.clickTimer) {
					app.timerRegistry.clearTimeout(this.clickTimer);
					AndroidSelectionMenu.cancelTextInputRequest('double_tap');
				} else {
					inputRequestForTap = AndroidSelectionMenu.isEditMode() && !isCalcEdit && isTouchTap && !!textTarget;
					AndroidSelectionMenu.imeDiag(
						'click_input_request=' + (inputRequestForTap ? 1 : 0) +
							' edit=' + (AndroidSelectionMenu.isEditMode() ? 1 : 0) +
							' calcEdit=' + (isCalcEdit ? 1 : 0),
					);
					if (inputRequestForTap && textTarget) {
						// End the previous selection gesture before a new caret request.
						// Otherwise pendingLongPressSelection blocks its keyboard reply.
						AndroidSelectionMenu.beginTextInputTap(textTarget);
					}
					(<any>this).sendClick(clickInfo, 1);
					if (!AndroidSelectionMenu.isEditMode()) app.map.focus(false);
				}
				this.clickTimer = app.timerRegistry.setTimeout('clicktimer', () => {
					if (this.clickCount === 2) {
						AndroidSelectionMenu.cancelTextInputRequest('double_tap');
						AndroidSelectionMenu.onDoubleTapAtSectionPoint(clickInfo.sendingPosition);
					} else if (this.clickCount > 1) {
						AndroidSelectionMenu.cancelTextInputRequest('multi_tap');
						(<any>this).sendClick(clickInfo, this.clickCount);
					} else if (inputRequestForTap) AndroidSelectionMenu.resolveTextInputTap();
					this.clickTimer = null;
					this.clickCount = 0;
				}, 250);
			};
		};
		installMouseControlHook();
		AndroidSelectionMenu.installTextInputLifecycleHooks();

		const installTextSelectionHook = () => {
			if (
				!app.map ||
				!app.map._docLayer ||
				typeof app.map._docLayer._onTextSelectionMsg !== 'function'
			) {
				window.setTimeout(installTextSelectionHook, 200);
				return;
			}

			const layer = app.map._docLayer;
			const original = layer._onTextSelectionMsg.bind(layer);
			layer._onTextSelectionMsg = function (textMsg: string) {
				original(textMsg);
				const payload = textMsg.replace('textselection:', '').trim();
				if (AndroidSelectionMenu.consumePresentationInputSelection(payload)) return;
				if (AndroidSelectionMenu.consumeIosPinchCancelledTextSelection(payload)) {
					return;
				}
				if (AndroidSelectionMenu.isProgrammaticSelectionSuppressed()) {
					AndroidSelectionMenu.clearTryShowRetry();
					AndroidSelectionMenu.hide();
					return;
				}
				if (
					AndroidSelectionMenu.pendingLongPressSelection &&
					payload &&
					payload !== 'EMPTY'
				) {
					AndroidSelectionMenu.selectionStartAcknowledged = true;
				}

				AndroidSelectionMenu.debugLog(
					'textselection payload=' +
						(payload === 'EMPTY' || payload === ''
							? 'EMPTY'
							: 'rects len=' + payload.length) +
						' preview=' + AndroidSelectionMenu.isPreviewWriterMode() +
						' edit=' + AndroidSelectionMenu.isEditMode() +
						' pending=' + AndroidSelectionMenu.pendingLongPressSelection +
						' gestureComplete=' + AndroidSelectionMenu.selectionGestureComplete +
						' dragActive=' + AndroidSelectionMenu.nativeSelectionDragActive +
						' startAck=' + AndroidSelectionMenu.selectionStartAcknowledged);

				// Preview (read-only) Writer mode: original gesture-driven logic.
				if (AndroidSelectionMenu.isPreviewWriterMode()) {
					if (payload && payload !== 'EMPTY') {
						const findBridge = (window as any).AndroidFindReplaceBridge;
						if (
							findBridge &&
							typeof findBridge.consumeSuppressSelectionMenu === 'function' &&
							findBridge.consumeSuppressSelectionMenu()
						) {
							AndroidSelectionMenu.hide();
							return;
						}
						if (AndroidSelectionMenu.nativeSelectionDragActive) {
							return;
						}
						if (AndroidSelectionMenu.shouldUseGestureTryShow()) {
							AndroidSelectionMenu.scheduleTryShowAfterGesture();
						} else if (!AndroidSelectionMenu.pendingLongPressSelection) {
							AndroidSelectionMenu.scheduleTryShowFromCoreSelection();
						}
					} else {
						AndroidSelectionMenu.onEmptyTextSelection();
					}
					return;
				}

				// Edit mode (Writer / Impress): same gesture-driven rules as preview —
				// do not pop the menu on every core textselection (e.g. leftover SelectAll).
				// Calc's menu is the cell bar shown on finger-up. An EMPTY
				// textselection is normal for a selected cell and must not cancel it.
				if (app.map && app.map.getDocType() === 'spreadsheet') {
					return;
				}
				if (
					AndroidSelectionMenu.isSelectionDoc() &&
					AndroidSelectionMenu.isEditMode()
				) {
					if (payload && payload !== 'EMPTY') {
						const findBridge = (window as any).AndroidFindReplaceBridge;
						if (
							findBridge &&
							typeof findBridge.consumeSuppressSelectionMenu === 'function' &&
							findBridge.consumeSuppressSelectionMenu()
						) {
							AndroidSelectionMenu.hide();
							return;
						}
						// Native long-press gesture still in flight: do NOT show the
						// menu overlay now — it would intercept the finger-up and break
						// the gesture (selection flash-away). finishTextSelectionDrag →
						// scheduleTryShowAfterGesture shows it after finger-up.
						if (AndroidSelectionMenu.nativeSelectionDragActive) {
							return;
						}
						if (AndroidSelectionMenu.shouldUseGestureTryShow()) {
							AndroidSelectionMenu.scheduleTryShowAfterGesture();
						} else if (!AndroidSelectionMenu.pendingLongPressSelection) {
							AndroidSelectionMenu.scheduleTryShowFromCoreSelection();
						}
					} else {
						AndroidSelectionMenu.onEmptyTextSelection();
					}
				}
			};
		};
		installTextSelectionHook();
		if (AndroidSelectionMenu.isIOS()) {
			AndroidSelectionMenu.installIosLongPress();
		}
	}

	/**
	 * iOS 没有原生长按桥，在浏览器里等 600ms 再走 onLongPressAt。
	 * Word、PPT、Excel 都走这里。坐标是 CSS 像素，再乘 dpiScale 给共用的 twips 计算。
	 */
	private static installIosLongPress(): () => void {
		MobileSelectionMagnifier.install();
		let longPressTimer = 0;
		let caretMenuTimer = 0;
		let multiTouchActive = false;
		let cancelCaretMenuForThisGesture = false;
		let presentationLensStarted = false;
		let startX = 0;
		let startY = 0;
		let caretTapCandidate: {
			x: number;
			y: number;
			docLayer: any;
			caret: { x1: number; y1: number; x2: number; y2: number };
		} | null = null;
		let annotationTapCandidate: {
			x: number;
			y: number;
			docLayer: any;
			commentId: string;
			commentKind: 'comment' | 'revision';
		} | null = null;
		let suppressCaretClick: { x: number; y: number; expiresAt: number } | null = null;
		const scale = () => app.dpiScale || 1;
		const clearLongPressTimer = () => {
			if (longPressTimer) {
				window.clearTimeout(longPressTimer);
				longPressTimer = 0;
			}
		};
		const clearCaretMenuTimer = () => {
			if (caretMenuTimer) {
				window.clearTimeout(caretMenuTimer);
				caretMenuTimer = 0;
			}
		};
		AndroidSelectionMenu.clearIosLongPressForHandle = () => {
			clearLongPressTimer();
			clearCaretMenuTimer();
			caretTapCandidate = null;
			annotationTapCandidate = null;
			AndroidSelectionMenu.pendingWriterCommentTap = null;
		};
		const matchesCaretCandidate = (candidate: NonNullable<typeof caretTapCandidate>) => {
			const hit = AndroidSelectionMenu.iosWriterCaretHitAtClient(candidate.x, candidate.y);
			const caret = app.file?.textCursor?.rectangle;
			return !!(
				hit &&
				hit.docLayer === candidate.docLayer &&
				caret &&
				caret.x1 === candidate.caret.x1 &&
				caret.y1 === candidate.caret.y1 &&
				caret.x2 === candidate.caret.x2 &&
				caret.y2 === candidate.caret.y2
			);
		};
		const isCaretTarget = (target: EventTarget | null): boolean => {
			if (!(target instanceof HTMLElement)) {
				return false;
			}
			return target.tagName === 'CANVAS' || !!target.closest('.cursor-handler');
		};
		const cancelLongPressForPinch = () => {
			MobileSelectionMagnifier.hide();
			if (
				AndroidSelectionMenu.nativeSelectionDragActive ||
				(AndroidSelectionMenu.pendingLongPressSelection &&
					!AndroidSelectionMenu.selectionGestureComplete)
			) {
				// prepareWordSelectionGesture already cleared any older selection;
				// clear only this unfinished long-press range and ignore its delayed
				// textselection reply, which can otherwise re-show the handles.
				AndroidSelectionMenu.iosPinchCancelledLongPress = true;
				AndroidSelectionMenu.cancelGesture();
				AndroidSelectionMenu.clearLocalTextSelection();
				if (app.socket && typeof app.socket.sendMessage === 'function') {
					app.socket.sendMessage('resetselection');
				}
			}
		};

		const onTouchStart = (e: TouchEvent) => {
			if (AndroidSelectionMenu.writerSelectionHandleTouchActive) {
				const mouseControl = app.sectionContainer?.getSectionWithName(
					app.CSections.MouseControl.name,
				) as MouseControl | undefined;
				mouseControl?.cancelWriterSelectionHandleTouch();
			}
			AndroidSelectionMenu.writerSelectionHandleTouchActive = false;
			AndroidSelectionMenu.pendingWriterCommentTap = null;
			AndroidSelectionMenu.suppressWriterCommentClick = null;
			if (e.touches.length !== 1 || multiTouchActive) {
				clearLongPressTimer();
				clearCaretMenuTimer();
				caretTapCandidate = null;
				annotationTapCandidate = null;
				suppressCaretClick = null;
				if (e.touches.length > 1) {
					multiTouchActive = true;
					const mouseControl = app.sectionContainer?.getSectionWithName(
						app.CSections.MouseControl.name,
					) as MouseControl | undefined;
					mouseControl?.cancelWriterSelectionHandleTouch();
					cancelLongPressForPinch();
				}
				return;
			}
			// A repeated single touchstart must not orphan a previous timer.
			clearLongPressTimer();
			if (caretMenuTimer) {
				clearCaretMenuTimer();
				cancelCaretMenuForThisGesture = true;
			} else {
				cancelCaretMenuForThisGesture = false;
			}
			suppressCaretClick = null;
			caretTapCandidate = null;
			annotationTapCandidate = null;
			AndroidSelectionMenu.iosPinchCancelledLongPress = false;
			presentationLensStarted = false;
			const touch = e.touches[0];
			if (!touch || !AndroidSelectionMenu.isSelectionDoc()) {
				return;
			}
			const target = e.target as HTMLElement | null;
			if (!isCaretTarget(target)) {
				return;
			}
			if (AndroidSelectionMenu.isPresentation() && target?.tagName === 'CANVAS' &&
				target !== document.getElementById('document-canvas')) return;
			// A new canvas gesture hands control back to the selection menu.
			if (AndroidSelectionMenu.isPresentation())
				(window as any).__coolWriterCharPanel?.close?.();
			startX = touch.clientX;
			startY = touch.clientY;
			AndroidSelectionMenu.lastIosGestureCss = { x: startX, y: startY };
			const commentHit = AndroidSelectionMenu.writerCommentHitAtClient(startX, startY);
			if (commentHit) {
				AndroidSelectionMenu.cancelTextInputRequest('writer_comment_info');
				AndroidSelectionMenu.clearKeyboardPreservation();
				annotationTapCandidate = {
					x: startX,
					y: startY,
					docLayer: commentHit.docLayer,
					commentId: commentHit.comment.id,
					commentKind: commentHit.comment.kind || 'comment',
				};
				AndroidSelectionMenu.pendingWriterCommentTap = {
					x: startX,
					y: startY,
					docLayer: commentHit.docLayer,
					commentId: commentHit.comment.id,
					commentKind: commentHit.comment.kind || 'comment',
					action: (window as any).MobileWriterComments?.isWriterCommentInfoActive?.(
						commentHit.comment.id,
						commentHit.comment.kind || 'comment',
					) ? 'dismiss' : 'show',
				};
			}
			if (!commentHit && !cancelCaretMenuForThisGesture) {
				const hit = AndroidSelectionMenu.iosWriterCaretHitAtClient(startX, startY);
				if (hit) {
					caretTapCandidate = {
						x: startX,
						y: startY,
						docLayer: hit.docLayer,
						// SimpleRectangle coordinates are prototype getters, so spread
						// would produce an empty snapshot.
						caret: {
							x1: hit.caret.x1,
							y1: hit.caret.y1,
							x2: hit.caret.x2,
							y2: hit.caret.y2,
						},
					};
				}
			}
			AndroidSelectionMenu.clearTryShowRetry();
			longPressTimer = window.setTimeout(() => {
				longPressTimer = 0;
				if (AndroidSelectionMenu.writerSelectionHandleTouchActive) {
					return;
				}
				caretTapCandidate = null;
				annotationTapCandidate = null;
				AndroidSelectionMenu.pendingWriterCommentTap = null;
				// PPT also accepts its cursor handle for the caret paste menu.
				// Other documents retain their handle's existing gesture behavior.
				if (target?.tagName === 'CANVAS' ||
					(AndroidSelectionMenu.isPresentation() && !!target?.closest('.cursor-handler'))) {
					AndroidSelectionMenu.onLongPressAt(
						startX * scale(),
						startY * scale(),
					);
					if (AndroidSelectionMenu.nativeSelectionDragActive && !AndroidSelectionMenu.isPresentation()) {
						MobileSelectionMagnifier.startAt(startX, startY);
					}
				}
			}, 600);
		};

		const onTouchMove = (e: TouchEvent) => {
			if (e.touches.length !== 1 || multiTouchActive) {
				clearLongPressTimer();
				caretTapCandidate = null;
				annotationTapCandidate = null;
				AndroidSelectionMenu.pendingWriterCommentTap = null;
				if (e.touches.length > 1) {
					multiTouchActive = true;
					cancelLongPressForPinch();
				}
				return;
			}
			const touch = e.touches[0];
			if (!touch) {
				return;
			}
			if (AndroidSelectionMenu.nativeSelectionDragActive) {
				AndroidSelectionMenu.lastIosGestureCss = {
					x: touch.clientX,
					y: touch.clientY,
				};
				if (!AndroidSelectionMenu.isPresentation() || presentationLensStarted) {
					MobileSelectionMagnifier.updateAt(touch.clientX, touch.clientY);
				} else if (AndroidSelectionMenu.selectionStartAcknowledged &&
					app.activeDocument?.activeView?.hasTextSelection) {
					// A slide press can hit a shape even while a text caret is visible.
					// Wait for the core to confirm a text range before showing the lens.
					presentationLensStarted = true;
					MobileSelectionMagnifier.startAt(touch.clientX, touch.clientY);
				}
				AndroidSelectionMenu.updateTextSelectionEndAt(
					touch.clientX * scale(),
					touch.clientY * scale(),
				);
				return;
			}
			// Movement beyond the slop means scrolling intent: cancel the pending long-press.
			if (
				longPressTimer &&
				Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) > 12
			) {
				window.clearTimeout(longPressTimer);
				longPressTimer = 0;
				caretTapCandidate = null;
				annotationTapCandidate = null;
				AndroidSelectionMenu.pendingWriterCommentTap = null;
			}
		};

		const onTouchEnd = (e: TouchEvent) => {
			MobileSelectionMagnifier.hide();
			if (AndroidSelectionMenu.writerSelectionHandleTouchActive) {
				clearLongPressTimer();
				const touch = e.changedTouches[0];
				if (touch) {
					suppressCaretClick = {
						x: touch.clientX,
						y: touch.clientY,
						expiresAt: Date.now() + 500,
					};
				}
				AndroidSelectionMenu.endIOSWriterHandleTouch();
				return;
			}
			if (e.touches.length > 0) {
				clearLongPressTimer();
				if (multiTouchActive) return;
			}
			clearLongPressTimer();
			multiTouchActive = false;
			const touch = e.changedTouches[0];
			if (
				annotationTapCandidate &&
				touch &&
				Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) <= 12
			) {
				const candidate = annotationTapCandidate;
				const hit = AndroidSelectionMenu.writerCommentHitAtClient(
					touch.clientX,
					touch.clientY,
				);
				annotationTapCandidate = null;
				caretTapCandidate = null;
				if (
					hit &&
					hit.docLayer === candidate.docLayer &&
					hit.comment.id === candidate.commentId &&
					hit.comment.kind === candidate.commentKind
				) {
					const comments = (window as any).MobileWriterComments;
					const point = AndroidSelectionMenu.viewPointToDocumentTwips(
						touch.clientX * scale(),
						touch.clientY * scale(),
					);
					const result = point && comments?.handleWriterCommentTap(point);
					if (result === 'shown') {
						AndroidSelectionMenu.pendingWriterCommentTap = null;
						AndroidSelectionMenu.suppressWriterCommentClick = {
							x: touch.clientX,
							y: touch.clientY,
							docLayer: candidate.docLayer,
							expiresAt: Date.now() + 800,
						};
						suppressCaretClick = {
							x: touch.clientX,
							y: touch.clientY,
							expiresAt: Date.now() + 800,
						};
						e.preventDefault();
						e.stopImmediatePropagation();
						AndroidSelectionMenu.cancelPendingTouchForCommentInfo();
						return;
					}
					if (result === 'dismissed') {
						AndroidSelectionMenu.pendingWriterCommentTap = null;
						suppressCaretClick = null;
						return;
					}
				}
			}
			AndroidSelectionMenu.pendingWriterCommentTap = null;
			if (
				caretTapCandidate &&
				!cancelCaretMenuForThisGesture &&
				touch &&
				Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) <= 12 &&
				matchesCaretCandidate(caretTapCandidate)
			) {
				const candidate = caretTapCandidate;
				caretTapCandidate = null;
				suppressCaretClick = {
					x: touch.clientX,
					y: touch.clientY,
					expiresAt: Date.now() + 800,
				};
				caretMenuTimer = window.setTimeout(() => {
					caretMenuTimer = 0;
					if (matchesCaretCandidate(candidate)) {
						AndroidSelectionMenu.showIOSWriterCaretMenu();
					}
				}, 320);
			} else {
				caretTapCandidate = null;
			}
			if (AndroidSelectionMenu.nativeSelectionDragActive) {
				const touch = e.changedTouches[0];
				if (touch) {
					AndroidSelectionMenu.lastIosGestureCss = {
						x: touch.clientX,
						y: touch.clientY,
					};
					AndroidSelectionMenu.finishTextSelectionDrag(
						touch.clientX * scale(),
						touch.clientY * scale(),
					);
				} else {
					AndroidSelectionMenu.finishTextSelectionDrag();
				}
			}
		};

		const onTouchCancel = (e: TouchEvent) => {
			MobileSelectionMagnifier.hide();
			if (AndroidSelectionMenu.writerSelectionHandleTouchActive) {
				clearLongPressTimer();
				AndroidSelectionMenu.endIOSWriterHandleTouch();
				const mouseControl = app.sectionContainer?.getSectionWithName(
					app.CSections.MouseControl.name,
				) as MouseControl | undefined;
				mouseControl?.cancelWriterSelectionHandleTouch();
				return;
			}
			// iOS 系统中断(控制中心/来电/应用切换)会发 touchcancel:
			// 清定时器,拖拽中则收尾,避免残留手势状态。
			clearLongPressTimer();
			clearCaretMenuTimer();
			caretTapCandidate = null;
			annotationTapCandidate = null;
			AndroidSelectionMenu.pendingWriterCommentTap = null;
			suppressCaretClick = null;
			const wasMultiTouch = multiTouchActive || e.touches.length > 1;
			if (wasMultiTouch && e.touches.length > 0) return;
			if (wasMultiTouch) cancelLongPressForPinch();
			multiTouchActive = false;
			if (wasMultiTouch) {
				if (AndroidSelectionMenu.nativeSelectionDragActive)
					AndroidSelectionMenu.cancelGesture();
				return;
			}
			if (AndroidSelectionMenu.nativeSelectionDragActive) {
				const touch = e.changedTouches[0];
				if (touch) {
					AndroidSelectionMenu.finishTextSelectionDrag(
						touch.clientX * scale(),
						touch.clientY * scale(),
					);
				} else {
					AndroidSelectionMenu.finishTextSelectionDrag();
				}
			}
		};

		document.addEventListener('touchstart', onTouchStart, { passive: true, capture: true });
		document.addEventListener('touchmove', onTouchMove, { passive: true });
		document.addEventListener('touchend', onTouchEnd, { passive: false, capture: true });
		document.addEventListener('touchcancel', onTouchCancel, { passive: true });
		const onCaretClick = (event: MouseEvent) => {
			const target = event.target;
			const suppression = suppressCaretClick;
			if (AndroidSelectionMenu.shouldSuppressWriterCommentClick(event)) {
				event.preventDefault();
				event.stopImmediatePropagation();
				return;
			}
			if (!suppression || !isCaretTarget(target)) {
				return;
			}
			if (
				Date.now() <= suppression.expiresAt &&
				event.detail > 0 &&
				Math.abs(event.clientX - suppression.x) <= 12 &&
				Math.abs(event.clientY - suppression.y) <= 12
			) {
				suppressCaretClick = null;
				event.preventDefault();
				event.stopImmediatePropagation();
			}
		};
		document.addEventListener('click', onCaretClick, true);
		return () => {
			clearLongPressTimer();
			AndroidSelectionMenu.clearIosLongPressForHandle = null;
			clearCaretMenuTimer();
		document.removeEventListener('touchstart', onTouchStart, true);
			document.removeEventListener('touchmove', onTouchMove);
			document.removeEventListener('touchend', onTouchEnd, true);
			document.removeEventListener('touchcancel', onTouchCancel);
			document.removeEventListener('click', onCaretClick, true);
		};
	}

	private static iosWriterCaretHitAtClient(
		clientX: number,
		clientY: number,
		allowPresentation: boolean = false,
	): { docLayer: any; caret: any } | null {
		if (
			!AndroidSelectionMenu.isMobileApp() ||
			(!AndroidSelectionMenu.isWriterDoc() && !(allowPresentation && AndroidSelectionMenu.isPresentation())) ||
			!AndroidSelectionMenu.isEditMode() ||
			!app.map?._docLayer ||
			!app.file?.textCursor?.visible ||
			AndroidSelectionMenu.hasVisibleTextSelection() ||
			(typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection() &&
				!(allowPresentation && AndroidSelectionMenu.isPresentation()))
		) {
			return null;
		}
		const caret = app.file.textCursor.rectangle;
		if (!caret) {
			return null;
		}
		const point = AndroidSelectionMenu.viewPointToDocumentTwips(
			clientX * (app.dpiScale || 1),
			clientY * (app.dpiScale || 1),
		);
		const tolerance = Math.round(
			8 * (app.dpiScale || 1) * app.pixelsToTwips,
		);
		const cursorHandle = document.querySelector('.cursor-handler') as HTMLElement | null;
		const handleRect = cursorHandle?.getBoundingClientRect();
		const handleStyle = cursorHandle ? window.getComputedStyle(cursorHandle) : null;
		const hitCursorHandle = !!(
			cursorHandle &&
			handleRect &&
			handleRect.width > 0 &&
			handleRect.height > 0 &&
			handleStyle?.display !== 'none' &&
			handleStyle?.visibility !== 'hidden' &&
			Number(handleStyle?.opacity ?? 1) > 0 &&
			clientX >= handleRect.left && clientX <= handleRect.right &&
			clientY >= handleRect.top && clientY <= handleRect.bottom
		);
		if (
			!point ||
			(!hitCursorHandle && (
				point.x < Math.min(caret.x1, caret.x2) - tolerance ||
				point.x > Math.max(caret.x1, caret.x2) + tolerance ||
				point.y < Math.min(caret.y1, caret.y2) - tolerance ||
				point.y > Math.max(caret.y1, caret.y2) + tolerance
			))
		) {
			return null;
		}
		return { docLayer: app.map._docLayer, caret };
	}

	private static writerCommentHitAtClient(
		clientX: number,
		clientY: number,
	): { docLayer: any; comment: { id: string; kind: 'comment' | 'revision' } } | null {
		if (
			!AndroidSelectionMenu.isMobileApp() ||
			!AndroidSelectionMenu.isWriterDoc() ||
			!app.map?._docLayer
		) {
			return null;
		}
		const comments = (window as any).MobileWriterComments;
		if (typeof comments?.findWriterInfoAtDocumentPoint !== 'function') {
			return null;
		}
		const point = AndroidSelectionMenu.viewPointToDocumentTwips(
			clientX * (app.dpiScale || 1),
			clientY * (app.dpiScale || 1),
		);
		const matches = point && comments.findWriterInfoAtDocumentPoint(point);
		const comment = matches?.find((item: any) =>
			comments.isWriterCommentInfoActive?.(item.id, item.kind),
		) || matches?.[0];
		return comment
			? {
				docLayer: app.map._docLayer,
				comment: { id: comment.id, kind: comment.kind || 'comment' },
			}
			: null;
	}

	/**
	 * iOS: a long press that selects nothing (blank page area, or an empty document)
	 * currently ends up with no menu at all, so 粘贴 is unreachable. iOS taps open the
	 * caret menu through a 320 ms tap timer, but a held press never reaches it.
	 * Broadcast the paste-only menu anchored at the press point instead; when the
	 * press did select text, the native selection menu still wins.
	 */
	private static isNonDocumentUiTarget(target: EventTarget | null): boolean {
		if (!(target instanceof Element)) return false;
		if (target.closest('input, textarea, select, [contenteditable="true"]')) {
			return !target.classList.contains('clipboard');
		}
		return !!target.closest(
			'.mobile-ai-sheet-root, .writer-function-sheet, .writer-find-sheet, [data-cool-mobile-ai-ui]',
		);
	}

	private static installIOSLongPressCaretMenuHook(): void {
		if (AndroidSelectionMenu.iosLongPressCaretHookInstalled) {
			return;
		}
		AndroidSelectionMenu.iosLongPressCaretHookInstalled = true;
		let pressStart = 0;
		let startX = 0;
		let startY = 0;
		let moved = false;
		const reset = () => {
			pressStart = 0;
			moved = false;
		};
		document.addEventListener('touchstart', (e: TouchEvent) => {
			if (AndroidSelectionMenu.isNonDocumentUiTarget(e.target)) {
				reset();
				return;
			}
			const touch = e.touches[0];
			if (!touch) return;
			pressStart = Date.now();
			startX = touch.clientX;
			startY = touch.clientY;
			moved = false;
		}, { capture: true, passive: true });
		document.addEventListener('touchmove', (e: TouchEvent) => {
			const touch = e.touches[0];
			if (!touch || !pressStart) return;
			if (Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) > 12) {
				moved = true;
			}
		}, { capture: true, passive: true });
		document.addEventListener('touchend', (e: TouchEvent) => {
			const heldMs = pressStart ? Date.now() - pressStart : 0;
			const touch = e.changedTouches[0];
			reset();
			if (AndroidSelectionMenu.isNonDocumentUiTarget(e.target)) return;
			if (!touch || moved || heldMs < 500) return;
			if (!AndroidSelectionMenu.isWriterDoc() || !AndroidSelectionMenu.isEditMode()) return;
			if (AndroidSelectionMenu.hasVisibleTextSelection()) return;
			AndroidSelectionMenu.showIOSWriterCaretMenu({ x: touch.clientX, y: touch.clientY });
		}, { capture: true, passive: true });
		document.addEventListener('touchcancel', reset, { capture: true, passive: true });
	}

	private static showIOSWriterCaretMenu(anchorCss?: { x: number; y: number }): void {
		if (AndroidSelectionMenu.isNonDocumentUiTarget(document.activeElement)) {
			return;
		}
		const caret = app.file?.textCursor?.rectangle;
		const layout = app.activeDocument?.activeLayout;
		if (AndroidSelectionMenu.hasVisibleTextSelection() || !app.sectionContainer) {
			return;
		}
		if (!caret || !layout || !app.file?.textCursor?.visible) {
			// Empty document, or a caret that is not painted yet: there is no caret
			// rectangle to anchor to, so a long press used to show no menu at all and
			// 粘贴 was unreachable. Anchor the paste-only menu at the press point.
			if (anchorCss) {
				const fallback = AndroidSelectionMenu.clampIosAnchor(
					Math.round(anchorCss.x),
					Math.round(anchorCss.y),
					Math.round(anchorCss.y) + 24,
				);
				MobileSelectionEvents.broadcastShow(
					{ anchorX: fallback.x, anchorY: fallback.y, anchorBottomY: fallback.bottomY },
					'',
					'text',
					false,
				);
			}
			return;
		}
		const scale = app.dpiScale || 1;
		const canvas = app.sectionContainer.getCanvasBoundingClientRect();
		const caretX = (caret.x1 + caret.x2) / 2;
		const caretTopY = layout.documentToViewY(new cool.SimplePoint(caretX, caret.y1));
		const caretBottomY = layout.documentToViewY(new cool.SimplePoint(caretX, caret.y2));
		const clamped = AndroidSelectionMenu.clampIosAnchor(
			Math.round(layout.documentToViewX(new cool.SimplePoint(caretX, caret.y1)) / scale) + canvas.x,
			Math.round(Math.min(caretTopY, caretBottomY) / scale) + canvas.y,
			Math.round(Math.max(caretTopY, caretBottomY) / scale) + canvas.y,
		);
		MobileSelectionEvents.broadcastShow(
			{ anchorX: clamped.x, anchorY: clamped.y, anchorBottomY: clamped.bottomY },
			'',
			'text',
			false,
		);
	}

	/** Android keeps its native long-press recognizer; this only classifies short taps. */
	private static installAndroidWriterTapHooks(): void {
		let startX = 0;
		let startY = 0;
		let startAt = 0;
		let multiTouch = false;
		const clearCandidates = () => {
			AndroidSelectionMenu.androidWriterCommentTapCandidate = null;
			AndroidSelectionMenu.androidWriterCaretTapCandidate = null;
			AndroidSelectionMenu.pendingWriterCommentTap = null;
			if (AndroidSelectionMenu.androidWriterCaretMenuTimer) {
				window.clearTimeout(AndroidSelectionMenu.androidWriterCaretMenuTimer);
				AndroidSelectionMenu.androidWriterCaretMenuTimer = 0;
			}
		};
		const isCaretTarget = (target: EventTarget | null): boolean => {
			if (!(target instanceof HTMLElement)) return false;
			return target.tagName === 'CANVAS' || !!target.closest('.cursor-handler');
		};
		const onTouchStart = (event: TouchEvent) => {
			clearCandidates();
			multiTouch = event.touches.length !== 1;
			if (multiTouch || AndroidSelectionMenu.writerSelectionHandleTouchActive ||
				AndroidSelectionMenu.nativeSelectionDragActive ||
				AndroidSelectionMenu.hasVisibleTextSelection() ||
				!AndroidSelectionMenu.isWriterDoc()) return;
			const touch = event.touches[0];
			if (!touch || !isCaretTarget(event.target)) return;
			startX = touch.clientX;
			startY = touch.clientY;
			startAt = Date.now();
			const commentHit = AndroidSelectionMenu.writerCommentHitAtClient(startX, startY);
			if (commentHit) {
				AndroidSelectionMenu.cancelTextInputRequest('writer_comment_info');
				AndroidSelectionMenu.clearKeyboardPreservation();
				AndroidSelectionMenu.androidWriterCommentTapCandidate = {
					x: startX,
					y: startY,
					docLayer: commentHit.docLayer,
					commentId: commentHit.comment.id,
					commentKind: commentHit.comment.kind || 'comment',
				};
				AndroidSelectionMenu.pendingWriterCommentTap = {
					...AndroidSelectionMenu.androidWriterCommentTapCandidate,
					action: (window as any).MobileWriterComments?.isWriterCommentInfoActive?.(
						commentHit.comment.id,
						commentHit.comment.kind || 'comment',
					) ? 'dismiss' : 'show',
				};
				return;
			}
			const caretHit = AndroidSelectionMenu.iosWriterCaretHitAtClient(startX, startY);
			if (!caretHit) return;
			AndroidSelectionMenu.androidWriterCaretTapCandidate = {
				x: startX,
				y: startY,
				docLayer: caretHit.docLayer,
				caret: {
					x1: caretHit.caret.x1,
					y1: caretHit.caret.y1,
					x2: caretHit.caret.x2,
					y2: caretHit.caret.y2,
				},
			};
		};
		const onTouchMove = (event: TouchEvent) => {
			if (event.touches.length !== 1 || multiTouch) {
				multiTouch = true;
				clearCandidates();
				return;
			}
			const touch = event.touches[0];
			if (touch && Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) > 12) {
				clearCandidates();
			}
		};
		const onTouchEnd = (event: TouchEvent) => {
			if (multiTouch) {
				clearCandidates();
				multiTouch = event.touches.length > 0;
				return;
			}
			const touch = event.changedTouches[0];
			if (!touch || Date.now() - startAt > 350 ||
				Math.abs(touch.clientX - startX) + Math.abs(touch.clientY - startY) > 12) {
				clearCandidates();
				return;
			}
			const commentCandidate = AndroidSelectionMenu.androidWriterCommentTapCandidate;
			if (commentCandidate) {
				const hit = AndroidSelectionMenu.writerCommentHitAtClient(touch.clientX, touch.clientY);
				if (hit && hit.docLayer === commentCandidate.docLayer &&
					hit.comment.id === commentCandidate.commentId &&
					hit.comment.kind === commentCandidate.commentKind) {
					const point = AndroidSelectionMenu.viewPointToDocumentTwips(
						touch.clientX * (app.dpiScale || 1), touch.clientY * (app.dpiScale || 1));
					const comments = (window as any).MobileWriterComments;
					const result = point && comments?.handleWriterCommentTap(point, undefined, {
						x: touch.clientX, y: touch.clientY,
					});
					if (result === 'shown') {
						AndroidSelectionMenu.suppressWriterCommentClick = {
							x: touch.clientX, y: touch.clientY,
							docLayer: commentCandidate.docLayer,
							expiresAt: Date.now() + 800,
						};
						AndroidSelectionMenu.cancelPendingTouchForCommentInfo();
						event.preventDefault();
						event.stopImmediatePropagation();
					} else if (result !== 'dismissed') {
						AndroidSelectionMenu.pendingWriterCommentTap = null;
					} else {
						// Let this second tap reach core; a compatibility click from the
						// previous info tap must not consume the caret placement click.
						AndroidSelectionMenu.pendingWriterCommentTap = null;
						AndroidSelectionMenu.suppressWriterCommentClick = null;
					}
				}
				AndroidSelectionMenu.androidWriterCommentTapCandidate = null;
				return;
			}
			const caretCandidate = AndroidSelectionMenu.androidWriterCaretTapCandidate;
			AndroidSelectionMenu.androidWriterCaretTapCandidate = null;
			if (!caretCandidate) return;
			AndroidSelectionMenu.androidWriterCaretMenuTimer = window.setTimeout(() => {
				AndroidSelectionMenu.androidWriterCaretMenuTimer = 0;
				const hit = AndroidSelectionMenu.iosWriterCaretHitAtClient(
					caretCandidate.x, caretCandidate.y);
				const caret = app.file?.textCursor?.rectangle;
				if (hit && hit.docLayer === caretCandidate.docLayer && caret &&
					caret.x1 === caretCandidate.caret.x1 && caret.y1 === caretCandidate.caret.y1 &&
					caret.x2 === caretCandidate.caret.x2 && caret.y2 === caretCandidate.caret.y2) {
					AndroidSelectionMenu.showAndroidWriterCaretMenu();
				}
			}, 120);
		};
		const onTouchCancel = () => {
			multiTouch = false;
			clearCandidates();
		};
		document.addEventListener('touchstart', onTouchStart, { capture: true, passive: true });
		document.addEventListener('touchmove', onTouchMove, { capture: true, passive: true });
		document.addEventListener('touchend', onTouchEnd, { capture: true, passive: false });
		document.addEventListener('touchcancel', onTouchCancel, { capture: true, passive: true });
		app.map?.on?.('docloaded', clearCandidates);
		app.map?.on?.('closeapp', clearCandidates);
	}

	private static showAndroidWriterCaretMenu(): void {
		const caret = app.file?.textCursor?.rectangle;
		const layout = app.activeDocument?.activeLayout;
		if (!caret || !layout || !app.file?.textCursor?.visible ||
			AndroidSelectionMenu.hasVisibleTextSelection() || !app.sectionContainer ||
			!AndroidSelectionMenu.isEditMode() ||
			(typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection() &&
				!AndroidSelectionMenu.isPresentation())) return;
		const scale = app.dpiScale || 1;
		const canvas = app.sectionContainer.getCanvasBoundingClientRect();
		const caretX = (caret.x1 + caret.x2) / 2;
		const x = Math.round(layout.documentToViewX(new cool.SimplePoint(caretX, caret.y1)) + canvas.x * scale);
		const top = Math.round(Math.min(
			layout.documentToViewY(new cool.SimplePoint(caretX, caret.y1)),
			layout.documentToViewY(new cool.SimplePoint(caretX, caret.y2))) + canvas.y * scale);
		const bottom = Math.round(Math.max(
			layout.documentToViewY(new cool.SimplePoint(caretX, caret.y1)),
			layout.documentToViewY(new cool.SimplePoint(caretX, caret.y2))) + canvas.y * scale);
		window.postMobileMessage('SELECTIONMENU caret ' + x + ' ' + top + ' ' + bottom);
	}
}

(window as any).AndroidSelectionMenu = AndroidSelectionMenu;
if ((window as any).ThisIsTheAndroidApp || (window as any).ThisIsTheiOSApp) {
	AndroidSelectionMenu.install();
}
