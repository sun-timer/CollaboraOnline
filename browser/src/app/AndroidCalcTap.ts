/*
 * Calc edit-mode cell tap bridge.
 * A short tap often never becomes a click: Android WebView drops it while the hidden
 * contenteditable holds IME focus, and iOS marks any finger wobble as a drag so the
 * canvas click is discarded. Either way the cell range stays selected.
 * Android: LOActivity / COWebView call dispatchTapAt() with physical pixels.
 * iOS: CanvasSectionContainer calls the iOS methods after section hit testing and
 * normal touch dispatch. Graphic sections keep their own move/resize handlers.
 */

class AndroidCalcTap {
	private static lastTapAt = 0;
	private static androidDispatchedAt = 0;
	private static readonly dedupeMs = 35;
	private static readonly doubleTapWindowMs = 350;
	private static lastCellTap: {
		at: number;
		x: number;
		y: number;
		docLayer: any;
		part: number;
		cell: string | null;
		editStarted?: boolean;
	} | null = null;
	private static cellMenuTimer = 0;
	private static androidMap: any = null;
	private static readonly androidReset = () => AndroidCalcTap.resetAndroidState();
	private static iosInstalled = false;
	private static iosDown: {
		x: number; y: number; at: number; identifier: number;
		docLayer: any; part: number; section: CanvasSectionObject;
	} | null = null;
	private static iosLastCellTap: {
		at: number; x: number; y: number;
		docLayer: any; part: number; cell: string | null;
	} | null = null;
	private static iosMap: any = null;
	private static readonly iosReset = () => AndroidCalcTap.resetIOSState();
	private static iosDispatchedAt = 0;
	private static iosIgnoreClickUntil = 0;
	private static iosMenuTimer = 0;
	private static readonly iosTapMaxMs = 450;
	private static readonly iosTapIdentityLifetimeMs = 5000;
	static readonly iosTapSlopCss = 5;

	private static report(message: string): void {
		if (window.ThisIsTheAndroidApp && typeof window.postMobileMessage === 'function') {
			window.postMobileMessage('CALC_CELL_TAP ' + message);
		}
		if ((window as any).ThisIsTheiOSApp) {
			console.log('calc_cell_tap: ' + message);
		}
	}

	/** True for the synthetic touch click after the native/iOS Calc tap bridge. */
	static shouldIgnoreWebClick(event?: MouseEvent): boolean {
		if (AndroidCalcTap.isIOSCalc()) {
			// Only suppress a compatibility click for a touch already owned by
			// the iOS grid path. Mouse/trackpad clicks still use MouseControl.
			if ((event as any)?.pointerType === 'mouse') return false;
			return Date.now() < AndroidCalcTap.iosIgnoreClickUntil;
		}
		if (event) {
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
		}
		if (AndroidSelectionMenu.isTouchGeneratedClick(event)) {
			return true;
		}
		const now = Date.now();
		return (
			(now - AndroidCalcTap.iosDispatchedAt >= 0 &&
				now - AndroidCalcTap.iosDispatchedAt < 400) ||
			(now - AndroidCalcTap.androidDispatchedAt >= 0 &&
				now - AndroidCalcTap.androidDispatchedAt < 400)
		);
	}

	static dispatchTapAt(viewX: number, viewY: number): boolean {
		if (AndroidCalcTap.isIOSCalc()) {
			return AndroidCalcTap.dispatchIOSTapAt(viewX, viewY);
		}
		try {
			const mobile =
				!!window.ThisIsTheAndroidApp || !!(window as any).ThisIsTheiOSApp;
			if (!mobile || !app.map) {
				AndroidCalcTap.report('skipped=no_map');
				return false;
			}
			if (!app.map._docLayer || app.map._docLayer._docType !== 'spreadsheet') {
				AndroidCalcTap.report('skipped=not_calc');
				return false;
			}
			if (!app.sectionContainer) {
				AndroidCalcTap.report('failed=no_container');
				return false;
			}

			// Native cell taps can bypass the DOM event which normally wakes the view.
			app.idleHandler.notifyActive();
			if (!app.idleHandler._active) app.idleHandler._activate();
			const now = Date.now();
			if (now - AndroidCalcTap.lastTapAt < AndroidCalcTap.dedupeMs) {
				return false;
			}
			AndroidCalcTap.lastTapAt = now;

			if (AndroidCalcTap.androidMap !== app.map) {
				AndroidCalcTap.androidMap?.off('scrolltopart docloaded', AndroidCalcTap.androidReset);
				AndroidCalcTap.resetAndroidState();
				AndroidCalcTap.androidMap = app.map;
				app.map.on('scrolltopart docloaded', AndroidCalcTap.androidReset);
			}
			// Prefer row/column header selection over single-cell tap (AndroidCalcTap regressed this).
			if (
				(window as any).AndroidCalcHeaderMenu &&
				typeof (window as any).AndroidCalcHeaderMenu.dispatchAtClient === 'function' &&
				(window as any).AndroidCalcHeaderMenu.dispatchAtClient(viewX, viewY, 'tap')
			) {
				AndroidCalcTap.androidDispatchedAt = now;
				AndroidCalcTap.lastCellTap = null;
				AndroidCalcTap.clearCellMenuTimer();
				AndroidCalcTap.report('header_handled');
				return true;
			}

			const position = app.sectionContainer.getCalcTapPositionAtClient(viewX, viewY);
			if (!position) {
				AndroidCalcTap.report('failed=no_pos');
				return false;
			}
			const docLayer = app.map._docLayer;
			const part = docLayer._selectedPart;
			const previousTap = AndroidCalcTap.lastCellTap;
			const cell = AndroidCalcTap.iosCellAt(position);
			const sameCell = previousTap && previousTap.docLayer === docLayer &&
				previousTap.part === part && cell !== null && previousTap.cell === cell &&
				now - previousTap.at <= AndroidCalcTap.iosTapIdentityLifetimeMs;
			AndroidCalcTap.clearCellMenuTimer();
			(window as any).AndroidCalcCellMenu?.dismiss();
			AndroidCalcTap.androidDispatchedAt = now;

			// Keep editing the current cell regardless of the double-tap timeout.
			// The visible caret and core cell bounds, rather than tap history, own input mode.
			const caret = app.file?.textCursor;
			const bounds = app.calc?.cellCursorRectangle;
			if (app.map.isEditMode() && caret?.visible && caret.rectangle &&
				bounds?.containsPoint([position.x, position.y]) &&
				bounds.containsPoint([caret.rectangle.x1, caret.rectangle.y1])) {
				AndroidCalcTap.lastCellTap = { at: now, x: position.x, y: position.y,
					docLayer, part, cell, editStarted: true };
				AndroidSelectionMenu.beginTextInputRequest({ x: caret.rectangle.x1, y: caret.rectangle.y1 });
				AndroidSelectionMenu.resolveTextInputTap();
				AndroidCalcTap.report('retain_cell_input=' + cell);
				return true;
			}
			if (sameCell && !previousTap.editStarted && now - previousTap.at > AndroidCalcTap.doubleTapWindowMs) {
				// Like iOS: a slow second tap requests the menu without sending
				// another core single-click, which can enter in-cell editing.
				previousTap.at = now;
				const tap = previousTap;
				AndroidCalcTap.cellMenuTimer = window.setTimeout(() => {
					AndroidCalcTap.cellMenuTimer = 0;
					if (AndroidCalcTap.lastCellTap !== tap || app.map?._docLayer !== docLayer ||
						docLayer._selectedPart !== part) return;
					AndroidCalcTap.lastCellTap = null;
					(window as any).AndroidCalcCellMenu?.showForAndroidTap(docLayer, part, cell);
				}, AndroidCalcTap.doubleTapWindowMs);
				AndroidCalcTap.report('repeat_tap_cell=' + cell);
			} else if (sameCell && !previousTap.editStarted) {
				// Preview keeps the selection, matching iOS; text input requires
				// an editable document and must never be requested in read-only mode.
				if (!app.map.isEditMode()) {
					previousTap.at = now;
					return true;
				}
				const address = app.calc?.cellAddress;
				const bounds = app.calc?.cellCursorRectangle;
				if (!app.calc?.cellCursorVisible || !address || !bounds ||
					address.x + ':' + address.y !== cell) {
					return true;
				}
				// The first tap identified this cell. Send the double click in document
				// coordinates so the canvas transform cannot move it across a row boundary.
				const x = Math.round((bounds.x1 + bounds.x2) / 2);
				const y = Math.round((bounds.y1 + bounds.y2) / 2);
				AndroidSelectionMenu.beginTextInputRequest({ x, y });
				docLayer._postMouseEvent('buttondown', x, y, 2, app.LOButtons.left, 0);
				docLayer._postMouseEvent('buttonup', x, y, 2, app.LOButtons.left, 0);
				AndroidCalcTap.lastCellTap = { at: now, x, y, docLayer, part, cell, editStarted: true };
				AndroidSelectionMenu.resolveTextInputTap();
				AndroidCalcTap.report('double_tap_cell=' + cell);
			} else {
				// Only switching/selecting cells commits a previous in-cell edit.
				if (app.map.isEditMode()) app.map._textInput?.blur();
				const tapPosition = app.sectionContainer.dispatchCalcTapAtClient(viewX, viewY, 1);
				if (!tapPosition) return false;
				AndroidCalcTap.lastCellTap = {
					at: now, x: tapPosition.x, y: tapPosition.y, docLayer, part, cell,
				};
				AndroidCalcTap.report('select_cell=' + cell);
			}
			AndroidCalcTap.report(
				'client=' +
					Math.round(viewX) +
					',' +
					Math.round(viewY) +
				' core=' +
					position.x +
					',' +
					position.y,
			);
			return true;
		} catch (e: any) {
			const msg = e && e.message ? e.message : String(e);
			AndroidCalcTap.report('failed=' + msg);
			return false;
		}
	}

	/** A new touch cancels a pending menu but may still complete a double tap. */
	static cancelAndroidCellMenu(): void {
		AndroidCalcTap.clearCellMenuTimer();
		(window as any).AndroidCalcCellMenu?.dismiss();
	}

	static resetAndroidState(): void {
		AndroidCalcTap.lastCellTap = null;
		AndroidCalcTap.cancelAndroidCellMenu();
	}

	static onAndroidCellCursor(): void {
		const previous = AndroidCalcTap.lastCellTap;
		if (!previous) return;
		if (previous.docLayer !== app.map?._docLayer || previous.part !== app.map._docLayer._selectedPart ||
			Date.now() - previous.at > AndroidCalcTap.iosTapIdentityLifetimeMs) {
			AndroidCalcTap.resetAndroidState();
			return;
		}
		const cursor = app.calc.cellCursorVisible && app.calc.cellCursorRectangle;
		if (!cursor) return; // Core can publish EMPTY before the new cell cursor.
		if (!cursor.containsPoint([previous.x, previous.y])) {
			AndroidCalcTap.resetAndroidState();
			return;
		}
		// Use core's canonical address for merged cells, as on iOS.
		const address = app.calc.cellAddress;
		if (address) previous.cell = address.x + ':' + address.y;
	}

	private static clearCellMenuTimer(): void {
		if (AndroidCalcTap.cellMenuTimer) {
			window.clearTimeout(AndroidCalcTap.cellMenuTimer);
			AndroidCalcTap.cellMenuTimer = 0;
		}
	}

	static isIOSCalc(): boolean {
		return !!(window as any).ThisIsTheiOSApp &&
			app.map?._docLayer?._docType === 'spreadsheet';
	}

	static resetIOSState(): void {
		AndroidCalcTap.clearIOSMenuTimer();
		if (!AndroidCalcTap.isIOSCalc() && !AndroidCalcTap.iosDown && !AndroidCalcTap.iosLastCellTap) return;
		AndroidCalcTap.iosDown = null;
		AndroidCalcTap.iosLastCellTap = null;
		if (AndroidCalcTap.isIOSCalc()) (window as any).AndroidCalcCellMenu?.dismiss();
	}

	private static ensureIOSMapListeners(): void {
		if (AndroidCalcTap.iosMap === app.map) return;
		if (AndroidCalcTap.iosMap) {
			AndroidCalcTap.iosMap.off('scrolltopart docloaded', AndroidCalcTap.iosReset);
		}
		AndroidCalcTap.resetIOSState();
		AndroidCalcTap.iosMap = app.map;
		app.map.on('scrolltopart docloaded', AndroidCalcTap.iosReset);
	}

	static beginIOSTouch(event: TouchEvent): void {
		if (!AndroidCalcTap.isIOSCalc()) return;
		AndroidCalcTap.ensureIOSMapListeners();
		if (event.touches.length !== 1) {
			AndroidCalcTap.resetIOSState();
			return;
		}
		const touch = event.touches[0];
		const section = app.sectionContainer.getIOSCalcSectionAtClient(
			touch.clientX, touch.clientY, event.target,
		);
		// A selected graphic is only excluded where its actual section or
		// handle is hit. Tapping the grid outside it must still deselect it.
		if (!section || section.name !== app.CSections.MouseControl.name) {
			// The next compatibility click belongs to this object/header, not
			// the grid touch that happened shortly before it.
			AndroidCalcTap.iosIgnoreClickUntil = 0;
			AndroidCalcTap.resetIOSState();
			return;
		}
		(window as any).AndroidCalcCellMenu?.dismiss();
		AndroidCalcTap.iosIgnoreClickUntil = Date.now() + 1000;
		AndroidCalcTap.iosDown = {
			x: touch.clientX, y: touch.clientY, at: Date.now(), identifier: touch.identifier,
			docLayer: app.map._docLayer, part: app.map._docLayer._selectedPart, section,
		};
	}

	static moveIOSTouch(event: TouchEvent): void {
		if (!AndroidCalcTap.isIOSCalc()) return;
		const down = AndroidCalcTap.iosDown;
		if (!down) return;
		const touch = event.touches[0];
		if (event.touches.length !== 1 || touch.identifier !== down.identifier ||
			(touch.clientX - down.x) ** 2 + (touch.clientY - down.y) ** 2 > AndroidCalcTap.iosTapSlopCss ** 2) {
			AndroidCalcTap.resetIOSState();
		}
	}

	static endIOSTouch(event: TouchEvent): void {
		if (!AndroidCalcTap.isIOSCalc()) return;
		const down = AndroidCalcTap.iosDown;
		AndroidCalcTap.iosDown = null;
		if (!down) return;
		AndroidCalcTap.iosIgnoreClickUntil = Date.now() + 700;
		const touch = event.changedTouches[0];
		if (event.touches.length || event.changedTouches.length !== 1 ||
			touch.identifier !== down.identifier || Date.now() - down.at > AndroidCalcTap.iosTapMaxMs ||
			down.docLayer !== app.map._docLayer || down.part !== app.map._docLayer._selectedPart ||
			app.sectionContainer.isDraggingSomething() ||
			(touch.clientX - down.x) ** 2 + (touch.clientY - down.y) ** 2 > AndroidCalcTap.iosTapSlopCss ** 2 ||
			app.sectionContainer.getIOSCalcSectionAtClient(touch.clientX, touch.clientY, event.target) !== down.section) {
			AndroidCalcTap.resetIOSState();
			return;
		}
		const scale = app.dpiScale || 1;
		AndroidCalcTap.dispatchIOSTapAt(touch.clientX * scale, touch.clientY * scale, down.at);
	}

	private static clearIOSMenuTimer(): void {
		if (!AndroidCalcTap.iosMenuTimer) return;
		window.clearTimeout(AndroidCalcTap.iosMenuTimer);
		AndroidCalcTap.iosMenuTimer = 0;
	}

	// A slow repeated tap may be the first half of a double tap on an already
	// selected cell, so the menu waits out the double-tap window first.
	private static scheduleIOSCellMenu(tap: NonNullable<typeof AndroidCalcTap.iosLastCellTap>): void {
		AndroidCalcTap.clearIOSMenuTimer();
		AndroidCalcTap.iosMenuTimer = window.setTimeout(() => {
			AndroidCalcTap.iosMenuTimer = 0;
			// A finger that went down inside the window decides on touch-up.
			if (AndroidCalcTap.iosDown || AndroidCalcTap.iosLastCellTap !== tap || !AndroidCalcTap.isIOSCalc() ||
				tap.docLayer !== app.map._docLayer || tap.part !== app.map._docLayer._selectedPart) return;
			AndroidCalcTap.iosLastCellTap = null;
			(window as any).AndroidCalcCellMenu?.showForIOSTap(tap.docLayer, tap.part, tap.cell);
		}, AndroidCalcTap.doubleTapWindowMs);
	}

	private static iosCellAt(position: { x: number; y: number }): string | null {
		const cursor = app.calc.cellCursorVisible && app.calc.cellCursorRectangle;
		const address = app.calc.cellAddress;
		if (cursor && address && cursor.containsPoint([position.x, position.y])) {
			return address.x + ':' + address.y;
		}
		const layer = app.map._docLayer;
		const geometry = layer.sheetGeometry;
		if (!geometry || geometry.getPart() !== layer._selectedPart) return null;
		// MouseControl.refreshPosition adds the viewed (or frozen-pane)
		// core-pixel origin; SimplePoint.x/y expose those pixels as tile twips.
		// Do not convert them again to print twips before querying geometry.
		const cell = geometry.getCellFromPos(new cool.Point(position.x, position.y), 'tiletwips');
		if (!Number.isFinite(cell.x) || !Number.isFinite(cell.y)) return null;
		return cell.x + ':' + cell.y;
	}

	static onIOSCellCursor(): void {
		if (!AndroidCalcTap.isIOSCalc()) return;
		AndroidSelectionMenu.onIOSCalcCellCursorUpdate();
		const previous = AndroidCalcTap.iosLastCellTap;
		const address = app.calc.cellAddress;
		if (!previous) return;
		if (previous.docLayer !== app.map._docLayer || previous.part !== app.map._docLayer._selectedPart ||
			Date.now() - previous.at > AndroidCalcTap.iosTapIdentityLifetimeMs) {
			AndroidCalcTap.resetIOSState();
			return;
		}
		const cursor = app.calc.cellCursorVisible && app.calc.cellCursorRectangle;
		// Calc may clear the old cursor before it publishes the newly selected
		// one. Keep the tap identity briefly through that transient EMPTY update;
		// a real cursor at a different address still invalidates it below.
		if (!cursor) return;
		if (!address || !cursor.containsPoint([previous.x, previous.y])) {
			AndroidCalcTap.resetIOSState();
			return;
		}
		// Core's address also canonicalizes merged cells after the first tap.
		previous.cell = address.x + ':' + address.y;
	}

	/** startedAt is the touch-down time; double taps are measured from the previous tap-up. */
	private static dispatchIOSTapAt(viewX: number, viewY: number, startedAt?: number): boolean {
		if (!AndroidCalcTap.isIOSCalc() || !app.sectionContainer) return false;
		const scale = app.dpiScale || 1;
		const section = app.sectionContainer.getIOSCalcSectionAtClient(viewX / scale, viewY / scale);
		if (!section || section.name !== app.CSections.MouseControl.name) return false;
		const position = app.sectionContainer.getCalcTapPositionAtClient(viewX, viewY);
		if (!position) return false;
		const now = Date.now();
		const docLayer = app.map._docLayer;
		const part = docLayer._selectedPart;
		const cell = AndroidCalcTap.iosCellAt(position);
		const previous = AndroidCalcTap.iosLastCellTap;
		const sameCell = previous && previous.docLayer === docLayer && previous.part === part &&
			now - previous.at <= AndroidCalcTap.iosTapIdentityLifetimeMs &&
			cell !== null && previous.cell === cell;
		AndroidCalcTap.iosDispatchedAt = now;
		AndroidCalcTap.iosIgnoreClickUntil = now + 700;
		const menuWasPending = !!AndroidCalcTap.iosMenuTimer;
		AndroidCalcTap.clearIOSMenuTimer();
		if (sameCell && (startedAt ?? now) - previous.at > AndroidCalcTap.doubleTapWindowMs) {
			previous.at = now;
			AndroidCalcTap.scheduleIOSCellMenu(previous);
			return true;
		}
		if (sameCell && !app.map.isEditMode()) {
			// Read-only repeated taps keep the selection. Never send the
			// second core click or request text input until edit mode is active.
			previous.at = now;
			if (menuWasPending) AndroidCalcTap.scheduleIOSCellMenu(previous);
			return true;
		}
		if (sameCell && app.map.isEditMode()) {
			AndroidCalcTap.iosLastCellTap = null;
			(window as any).AndroidCalcCellMenu?.dismiss();
			AndroidSelectionMenu.beginTextInputRequest(position);
			app.sectionContainer.dispatchCalcTapAtClient(viewX, viewY, 2);
			AndroidSelectionMenu.resolveTextInputTap();
			return true;
		}
		(window as any).AndroidCalcCellMenu?.dismiss();
		if (app.map.isEditMode()) app.map._textInput?.blur();
		app.sectionContainer.dispatchCalcTapAtClient(viewX, viewY, 1);
		AndroidCalcTap.iosLastCellTap = { at: now, x: position.x, y: position.y, docLayer, part, cell };
		return true;
	}

	/** A grid long-press selects once; it must never be interpreted as a double tap. */
	static selectIOSLongPress(viewX: number, viewY: number): boolean {
		if (!AndroidCalcTap.isIOSCalc() || !app.sectionContainer) return false;
		const position = app.sectionContainer.getCalcTapPositionAtClient(viewX, viewY);
		if (!position) return false;
		const cell = AndroidCalcTap.iosCellAt(position);
		if (cell === null) return false;
		AndroidCalcTap.resetIOSState();
		AndroidSelectionMenu.cancelTextInputRequest('calc_long_press');
		AndroidCalcTap.iosIgnoreClickUntil = Date.now() + 700;
		const layer = app.map._docLayer;
		app.sectionContainer.dispatchCalcTapAtClient(viewX, viewY, 1);
		(window as any).AndroidCalcCellMenu?.showForIOSTap(layer, layer._selectedPart, cell);
		return true;
	}

	static installIOS(): void {
		if (AndroidCalcTap.iosInstalled || !(window as any).ThisIsTheiOSApp) {
			return;
		}
		AndroidCalcTap.iosInstalled = true;
		// CanvasSectionContainer owns grid dispatch. These listeners only clear
		// stale cell identities when the user leaves the canvas or cancels.
		document.addEventListener(
			'touchstart',
			(event: TouchEvent) => {
				if (!AndroidCalcTap.isIOSCalc()) {
					if (AndroidCalcTap.iosLastCellTap || AndroidCalcTap.iosDown) AndroidCalcTap.resetIOSState();
					return;
				}
				// A menu action owns this touch. Resetting the grid here dismisses
				// the button before touchend/click can dispatch its operation.
				if ((event.target as HTMLElement | null)?.closest?.('.fabric-selection-menu')) return;
				AndroidCalcTap.ensureIOSMapListeners();
				const touch = event.touches[0];
				if (event.touches.length !== 1 || !app.sectionContainer?.getIOSCalcSectionAtClient(
					touch.clientX, touch.clientY, event.target,
				)) AndroidCalcTap.resetIOSState();
			},
			true,
		);
		document.addEventListener(
			'touchcancel',
			AndroidCalcTap.iosReset,
			true,
		);
		app.events.on('updatepermission', AndroidCalcTap.iosReset);
	}
}

function bootIOSCalcTap(): void {
	AndroidCalcTap.installIOS();
}
bootIOSCalcTap();
if (typeof document !== 'undefined' && document.readyState === 'loading') {
	document.addEventListener('DOMContentLoaded', bootIOSCalcTap, { once: true });
}

(window as any).AndroidCalcTap = AndroidCalcTap;
