/** Tracks the usable App viewport without rebuilding a panel or its inputs. */
class MobileDocumentPanelViewport {
	private nativeHeight?: number;
	private nativeVisibleHeight?: number;
	private keyboardTop = Infinity;
	private listening = false;
	private readonly refresh = (): void => this.update();
	private readonly keyboard = (event: Event): void => {
		const detail = (event as CustomEvent).detail;
		if (
			!detail ||
			!Number.isFinite(detail.webViewHeight) ||
			detail.webViewHeight <= 0 ||
			!Number.isFinite(detail.visibleHeight)
		)
			return;
		this.nativeHeight = detail.webViewHeight;
		this.nativeVisibleHeight = Math.max(0, detail.visibleHeight);
		this.update();
	};
	private readonly rotate = (): void => {
		this.nativeHeight = this.nativeVisibleHeight = undefined;
		this.update();
	};
	private readonly focus = (event: Event): void => {
		const target = event.target;
		if (!(target instanceof window.HTMLElement)) return;
		const schedule =
			window.requestAnimationFrame?.bind(window) ??
			((callback: FrameRequestCallback) => window.setTimeout(callback, 0));
		schedule(() => {
			if (!this.listening || !this.root.contains(target)) return;
			const overlay = Number.isFinite(this.keyboardTop);
			const panel = overlay
				? target.closest<HTMLElement>('.writer-function-inline-subpage__body, .mobile-ai-sheet-body')
				: this.root.querySelector<HTMLElement>(
					'.writer-function-sheet__body, .mobile-ai-sheet-body, .writer-find-sheet__main',
				);
			if (!panel || !panel.contains(target)) return;
			const field = target.getBoundingClientRect();
			const bounds = panel.getBoundingClientRect();
			const visibleBottom = Math.min(bounds.bottom, this.keyboardTop);
			let delta = field.bottom - visibleBottom + 8;
			// Keep the first line visible even when the keyboard covers most of the field.
			if (overlay) delta = Math.min(delta, field.top - bounds.top - 8);
			if (delta > 0)
				panel.scrollTop += delta;
			else if (field.top < bounds.top + 8)
				panel.scrollTop -= bounds.top - field.top + 8;
		});
	};

	private readonly root: HTMLElement;
	constructor(root: HTMLElement) {
		this.root = root;
	}

	open(): void {
		const appWindow = window as any;
		if (
			this.listening ||
			!(appWindow.ThisIsTheiOSApp || appWindow.ThisIsTheAndroidApp)
		)
			return;
		this.listening = true;
		window.addEventListener('resize', this.refresh);
		window.addEventListener('orientationchange', this.rotate);
		window.addEventListener('cool-ios-keyboard-frame', this.keyboard);
		window.visualViewport?.addEventListener('resize', this.refresh);
		window.visualViewport?.addEventListener('scroll', this.refresh);
		this.root.addEventListener('focusin', this.focus);
		this.update();
	}

	close(): void {
		this.listening = false;
		window.removeEventListener('resize', this.refresh);
		window.removeEventListener('orientationchange', this.rotate);
		window.removeEventListener('cool-ios-keyboard-frame', this.keyboard);
		window.visualViewport?.removeEventListener('resize', this.refresh);
		window.visualViewport?.removeEventListener('scroll', this.refresh);
		this.root.removeEventListener('focusin', this.focus);
		this.nativeHeight = this.nativeVisibleHeight = undefined;
	}

	private update(): void {
		if (!this.listening) return;
		const angle = (window as any).orientation;
		const nativeLandscape = (window as any).__coolDocumentWindowLandscape;
		const landscape =
			typeof nativeLandscape === 'boolean' ? nativeLandscape :
			typeof angle === 'number'
				? Math.abs(angle) === 90
				: window.screen?.orientation?.type
					? window.screen.orientation.type.startsWith('landscape')
					: window.innerWidth > window.innerHeight;
		const iosFunctionSheet =
			!!(window as any).ThisIsTheiOSApp &&
			this.root.classList.contains('writer-function-sheet');
		const iosLandscapeKeepSize = landscape && !!window.ThisIsTheiOSApp &&
			!this.root.classList.contains('mobile-ai-assistant-root') &&
			(this.root.classList.contains('mobile-ai-sheet-root') ||
				!!this.root.querySelector('.writer-comment-sheet'));
		// With the fixed 1:1 app viewport, WKWebView bounds stay stable even
		// when WebKit subtracts the bottom safe area from innerHeight during IME.
		const layoutHeight = iosLandscapeKeepSize && this.nativeHeight
			? this.nativeHeight : window.innerHeight;
		const viewport = window.visualViewport;
		const top = Math.max(0, viewport?.offsetTop ?? 0);
		let bottom = viewport ? viewport.offsetTop + viewport.height : window.innerHeight;
		if (this.nativeHeight && this.nativeVisibleHeight !== undefined)
			bottom = Math.min(bottom, this.nativeVisibleHeight * layoutHeight / this.nativeHeight);
		this.keyboardTop = iosLandscapeKeepSize ? bottom : Infinity;
		if (window.ThisIsTheiOSApp) {
			const overlap = Math.max(0, layoutHeight - this.keyboardTop);
			this.root.style.setProperty('--document-panel-overlap', `${overlap}px`);
		}
		this.root.classList.add('mobile-document-panel-viewport');
		this.root.classList.toggle(
			'mobile-document-panel-viewport--landscape',
			landscape && !window.ThisIsTheAndroidApp,
		);
		// Native keeps the WebView full height for landscape comments and AI tasks.
		// Only their scrollable content needs to avoid the covered portion.
		const fullHeight = iosFunctionSheet || iosLandscapeKeepSize;
		this.root.style.setProperty('--document-panel-top', fullHeight ? '0px' : `${top}px`);
		this.root.style.setProperty('--document-panel-height', fullHeight
			? (landscape ? `${layoutHeight}px` : '100%')
			: `${Math.max(0, bottom - top)}px`);
		const active = document.activeElement;
		if (active && this.root.contains(active))
			this.focus({ target: active } as unknown as Event);
	}
}

/*
 * Shared Browser BottomSheet-like surface for mobile AI UI.
 */

type MobileAiSheetPresentation = 'bottom' | 'writer';

interface MobileAiSheetOptions {
	title: string;
	/** Android WAI 居中圆角卡；默认 bottom 为 AI 助手/功能列表底 sheet */
	presentation?: MobileAiSheetPresentation;
	landscapePresentation?: 'wide' | 'side' | 'center';
	/** Adapt this sheet to the iOS Calc assistant keyboard viewport. */
	keyboardAvoidance?: boolean | (() => boolean);
	/** writer 头图（MobileAiOperationIcons），与 Android 40dp 任务图标一致 */
	taskType?: string;
	onClose?: () => void;
}

/** Android lolib_ic_ai_assistant_logo (32dp, viewport 64). */
const MOBILE_AI_LOGO_SVG =
	'<svg viewBox="0 0 64 64" width="28" height="28" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">' +
	'<defs><linearGradient id="aiLogoGrad" x1="7.529" y1="16.941" x2="68.58" y2="30.29" gradientUnits="userSpaceOnUse">' +
	'<stop offset="0" stop-color="#1278d9"/><stop offset="1" stop-color="#30d83c"/></linearGradient></defs>' +
	'<path fill="url(#aiLogoGrad)" fill-rule="evenodd" d="M37.592,13.08C43.192,11.075 51.3,12.708 55.193,14.521C60.654,17.064 64.538,20.885 63.832,25.365C62.95,30.965 57.233,31.285 52.952,31.285C46.818,31.285 39.243,28.477 37.673,27.869C37.808,27.564 37.945,27.266 38.083,26.974C39.054,24.92 40.061,23.304 41.326,21.991C46.184,24.02 50.919,25.045 55.993,25.045C59.352,25.045 60.763,22.892 59.993,20.726C58.341,16.086 47.189,15.995 43.193,18.325C36.9,21.995 35.672,28.405 31.033,40.245C27.131,50.2 17.112,53.484 9.432,50.646C2.072,47.925 -0.248,40.813 0.433,34.755C1.22,27.755 4.9,23.606 9.432,20.886C16.604,16.582 27.765,18.167 28.68,18.306C28.59,18.441 28.496,18.578 28.405,18.719C27.524,20.071 26.582,21.678 25.514,23.599C24.892,23.545 20.754,23.211 18.073,23.606C11.62,24.555 7.244,27.136 5.432,32.245C3.62,37.355 7.353,41.525 12.153,41.045C18.712,40.389 22.003,33.775 25.592,27.125C31.032,17.045 32.9,14.76 37.592,13.08Z"/>' +
	'<path fill="none" stroke="#ec5d1f" stroke-width="3.2" d="M38.019,36.837H60.099"/>' +
	'<path fill="none" stroke="#ec5d1f" stroke-width="3.2" d="M35.46,42.917H47.3"/>' +
	'<path fill="none" stroke="#ec5d1f" stroke-width="3.2" d="M31.94,48.998H62.98"/>' +
	'</svg>';

/** iOS dialog close icon: 16pt, 2.2pt round stroke, matching CardCloseX. */
const MOBILE_AI_IOS_CLOSE_SVG =
	'<svg viewBox="0 0 16 16" width="16" height="16" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">' +
	'<path d="M1.6 1.6L14.4 14.4M14.4 1.6L1.6 14.4" fill="none" stroke="#1f1f1f" stroke-width="2.2" stroke-linecap="round"/>' +
	'</svg>';

/** Android lolib_ic_dialog_close (viewport 48). */
const MOBILE_AI_CLOSE_SVG =
	'<svg viewBox="0 0 48 48" width="24" height="24" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">' +
	'<path fill="rgba(0,0,0,0.9)" d="M31.56,8.56C31.84,8.24 31.98,7.88 31.98,7.48C31.98,7.08 31.84,6.733 31.56,6.44C31.266,6.12 30.913,5.96 30.5,5.96C30.086,5.96 29.733,6.12 29.44,6.44L16,19.88L2.56,6.44C2.266,6.12 1.913,5.96 1.5,5.96C1.086,5.96 0.72,6.12 0.4,6.44C0.146,6.733 0.02,7.08 0.02,7.48C0.02,7.88 0.146,8.24 0.4,8.56L13.88,22L0.4,35.4C0.146,35.72 0.02,36.087 0.02,36.5C0.02,36.913 0.146,37.267 0.4,37.56C0.72,37.813 1.086,37.947 1.5,37.96C1.913,37.973 2.266,37.84 2.56,37.56L16,24.12L29.44,37.56C29.733,37.84 30.086,37.98 30.5,37.98C30.913,37.98 31.266,37.84 31.56,37.56C31.84,37.267 31.98,36.913 31.98,36.5C31.98,36.087 31.84,35.72 31.56,35.4L18.12,22L31.56,8.56Z"/>' +
	'</svg>';

class MobileAiSheet {
	private readonly documentViewport: MobileDocumentPanelViewport;
	readonly root: HTMLDivElement;
	readonly panel: HTMLDivElement;
	readonly body: HTMLDivElement;
	private readonly title: HTMLElement;
	readonly closeButton: HTMLButtonElement;
	private readonly onClose?: () => void;
	private keyboardAvoidance = false;
	private readonly shouldAvoidKeyboard: () => boolean;
	private visualViewport?: VisualViewport;
	private nativeKeyboardFrame?: { visibleHeight: number; webViewHeight: number };
	private readonly onViewportChange = (): void => this.updateKeyboardViewport();

	/** Hides the mobile copy/paste or selection menu without dropping the range. */
	private static hideSelectionMenus(): void {
		try {
			if (typeof AndroidSelectionMenu !== 'undefined' &&
				typeof AndroidSelectionMenu.hide === 'function') {
				AndroidSelectionMenu.hide();
			}
			if (typeof MobileSelectionEvents !== 'undefined' &&
				typeof (MobileSelectionEvents as any).broadcastHide === 'function') {
				(MobileSelectionEvents as any).broadcastHide();
			}
		} catch (_error) {
			// Best effort: a missing menu implementation must not block the sheet.
		}
	}
	private readonly onOrientationChange = (): void => {
		this.nativeKeyboardFrame = undefined;
		this.updateKeyboardViewport();
	};
	private readonly onNativeKeyboardFrame = (event: Event): void => {
		const detail = (event as CustomEvent<{
			visibleHeight?: number;
			keyboardOverlap?: number;
			webViewHeight?: number;
		}>).detail;
		if (
			!detail ||
			typeof detail.visibleHeight !== 'number' ||
			!Number.isFinite(detail.visibleHeight) ||
			typeof detail.webViewHeight !== 'number' ||
			!Number.isFinite(detail.webViewHeight) ||
			detail.webViewHeight <= 0
		) {
			return;
		}
		if (
			(detail.keyboardOverlap !== undefined && detail.keyboardOverlap <= 0) ||
			detail.visibleHeight >= detail.webViewHeight - 1
		) {
			this.nativeKeyboardFrame = undefined;
		} else {
			this.nativeKeyboardFrame = {
				visibleHeight: Math.max(0, detail.visibleHeight),
				webViewHeight: detail.webViewHeight,
			};
		}
		this.updateKeyboardViewport();
	};

	constructor(options: MobileAiSheetOptions) {
		this.onClose = options.onClose;
		this.shouldAvoidKeyboard =
			typeof options.keyboardAvoidance === 'function'
				? options.keyboardAvoidance
				: () => !!options.keyboardAvoidance;
		const writer = options.presentation === 'writer';
		this.root = document.createElement('div');
		this.documentViewport = new MobileDocumentPanelViewport(this.root);
		this.root.setAttribute('role', 'presentation');
		this.root.setAttribute('data-cool-mobile-ai-ui', '1');
		if ((window as any).ThisIsTheiOSApp && options.taskType) {
			this.root.dataset.iosAiTask = options.taskType;
		}
		this.root.dataset.landscapePresentation = options.landscapePresentation || (writer ? 'center' : 'side');
		this.root.className =
			'mobile-ai-sheet-root' +
			(writer ? ' mobile-ai-sheet-root--writer' : '');
		this.root.onclick = (event) => {
			if (event.target === this.root) {
				this.close();
			}
		};

		this.panel = document.createElement('div');
		this.panel.setAttribute('role', 'dialog');
		this.panel.setAttribute('aria-modal', 'true');
		this.panel.className =
			'mobile-ai-sheet-panel' +
			(writer ? ' mobile-ai-sheet-panel--writer' : '');
		this.panel.addEventListener('mousedown', (event) => event.stopPropagation());
		this.panel.addEventListener('touchstart', (event) => event.stopPropagation(), {
			passive: true,
		});
		this.root.appendChild(this.panel);

		const header = document.createElement('header');
		header.className =
			'mobile-ai-sheet-header' +
			(writer ? ' mobile-ai-sheet-header--writer' : '');

		const headerLeading = document.createElement('span');
		headerLeading.className = 'mobile-ai-sheet-header-leading';
		headerLeading.setAttribute('aria-hidden', 'true');
		if (writer && options.taskType) {
			headerLeading.innerHTML = MobileAiOperationIcons.svgFor(options.taskType);
		}
		header.appendChild(headerLeading);

		const titleRow = document.createElement('div');
		titleRow.className = 'mobile-ai-sheet-title-row';
		if (!writer) {
			const logo = document.createElement('span');
			logo.className = 'mobile-ai-sheet-logo';
			logo.innerHTML = MOBILE_AI_LOGO_SVG;
			titleRow.appendChild(logo);
		}
		this.title = document.createElement('span');
		this.title.className = 'mobile-ai-sheet-title';
		this.title.textContent = options.title;
		titleRow.appendChild(this.title);
		header.appendChild(titleRow);

		this.closeButton = document.createElement('button');
		this.closeButton.type = 'button';
		this.closeButton.className = 'mobile-ai-sheet-close';
		this.closeButton.innerHTML = this.defaultCloseSvg();
		this.closeButton.setAttribute('aria-label', '关闭');
		this.closeButton.tabIndex = -1;
		this.closeButton.onclick = () => this.close();
		header.appendChild(this.closeButton);
		this.panel.appendChild(header);

		this.body = document.createElement('div');
		this.body.className =
			'mobile-ai-sheet-body' +
			(writer ? ' mobile-ai-sheet-body--writer' : '');
		if (writer) {
			this.body.addEventListener('focusin', (event) => {
				const target = event.target;
				if (!(target instanceof HTMLElement)) {
					return;
				}
				window.setTimeout(() => this.keepFieldInView(target), 280);
			});
		}
		this.panel.appendChild(this.body);
	}

	/** Scroll only the sheet body, so the keyboard does not move the document. */
	private keepFieldInView(target: HTMLElement): void {
		if (!this.root.parentElement || !this.body.contains(target)) {
			return;
		}
		const bodyRect = this.body.getBoundingClientRect();
		const targetRect = target.getBoundingClientRect();
		if (targetRect.bottom > bodyRect.bottom - 8) {
			this.body.scrollTop += targetRect.bottom - bodyRect.bottom + 12;
		} else if (targetRect.top < bodyRect.top + 8) {
			this.body.scrollTop -= bodyRect.top - targetRect.top + 12;
		}
	}

	private defaultCloseSvg(): string {
		return (window as any).ThisIsTheiOSApp
			? MOBILE_AI_IOS_CLOSE_SVG
			: MOBILE_AI_CLOSE_SVG;
	}

	setTitle(title: string): void {
		this.title.textContent = title;
	}

	setImpressOperationsMode(enabled: boolean): void {
		this.root.classList.toggle('mobile-ai-sheet--impress-operations', enabled);
		const logo = this.panel.querySelector('.mobile-ai-sheet-logo');
		if (logo) {
			logo.innerHTML = enabled
				? MobileAiOperationIcons.impressLogoSvg()
				: MOBILE_AI_LOGO_SVG;
		}
		this.closeButton.innerHTML = enabled
			? MobileAiOperationIcons.impressCloseSvg()
			: this.defaultCloseSvg();
	}

	setBody(content: HTMLElement): void {
		this.body.replaceChildren(content);
	}

	open(focusElement?: HTMLElement | null): void {
		// A paste/selection menu left over from the text the user selected would
		// sit on top of this sheet. The sheet owns the screen from here on; the
		// document selection itself is untouched.
		MobileAiSheet.hideSelectionMenus();
		this.unbindKeyboardViewport();
		this.keyboardAvoidance = this.shouldAvoidKeyboard();
		this.root.classList.toggle('mobile-ai-sheet-root--ios-keyboard', this.keyboardAvoidance);
		this.body.style.display = this.keyboardAvoidance ? 'flex' : '';
		this.body.style.flexDirection = this.keyboardAvoidance ? 'column' : '';
		this.body.style.flex = this.keyboardAvoidance ? '1 1 auto' : '';
		this.body.style.minHeight = this.keyboardAvoidance ? '0' : '';
		this.body.style.overflow = this.keyboardAvoidance ? 'hidden' : '';
		if (!this.root.parentElement) {
			document.body.appendChild(this.root);
		}
		this.bindKeyboardViewport();
		this.documentViewport.open();
		if (!focusElement) {
			return;
		}
		focusElement.focus();
		window.setTimeout(() => {
			if (this.root.parentElement && document.activeElement !== focusElement) {
				focusElement.focus();
			}
		}, 0);
	}

	close(): void {
		this.documentViewport.close();
		const active = document.activeElement as HTMLElement | null;
		if (active && this.root.contains(active) && typeof active.blur === 'function') {
			active.blur();
		}
		this.unbindKeyboardViewport();
		this.root.remove();
		if (this.onClose) {
			this.onClose();
		}
	}

	private bindKeyboardViewport(): void {
		if (!this.keyboardAvoidance) {
			return;
		}
		this.visualViewport = window.visualViewport || undefined;
		if (this.visualViewport) {
			this.visualViewport.addEventListener('resize', this.onViewportChange);
			this.visualViewport.addEventListener('scroll', this.onViewportChange);
		}
		window.addEventListener('cool-ios-keyboard-frame', this.onNativeKeyboardFrame);
		window.addEventListener('resize', this.onViewportChange);
		window.addEventListener('orientationchange', this.onOrientationChange);
		this.root.addEventListener('focusin', this.onViewportChange);
		this.root.addEventListener('focusout', this.onViewportChange);
		this.updateKeyboardViewport();
	}

	private unbindKeyboardViewport(): void {
		if (this.visualViewport) {
			this.visualViewport.removeEventListener('resize', this.onViewportChange);
			this.visualViewport.removeEventListener('scroll', this.onViewportChange);
			this.visualViewport = undefined;
		}
		window.removeEventListener('cool-ios-keyboard-frame', this.onNativeKeyboardFrame);
		window.removeEventListener('resize', this.onViewportChange);
		window.removeEventListener('orientationchange', this.onOrientationChange);
		this.root.removeEventListener('focusin', this.onViewportChange);
		this.root.removeEventListener('focusout', this.onViewportChange);
		this.nativeKeyboardFrame = undefined;
		this.root.classList.remove('mobile-ai-sheet-root--compact-keyboard');
		this.root.style.removeProperty('top');
		this.root.style.removeProperty('height');
		this.root.style.removeProperty('box-sizing');
		this.panel.style.removeProperty('max-height');
	}

	private updateKeyboardViewport(): void {
		if (!this.keyboardAvoidance || !this.root.parentElement) {
			return;
		}
		const nativeLandscape = (window as any).__coolDocumentWindowLandscape;
		const landscape =
			typeof nativeLandscape === 'boolean'
				? nativeLandscape
				: window.innerWidth > window.innerHeight;
		if (
			landscape &&
			!!(window as any).ThisIsTheiOSApp &&
			!this.root.classList.contains('mobile-ai-assistant-root')
		) {
			// Let the shared document viewport size the task, including after rotation.
			this.root.classList.remove('mobile-ai-sheet-root--compact-keyboard');
			this.root.style.removeProperty('height');
			this.root.style.removeProperty('top');
			this.panel.style.removeProperty('max-height');
			return;
		}
		const top = this.visualViewport?.offsetTop ?? 0;
		let visibleBottom = this.visualViewport
			? this.visualViewport.offsetTop + this.visualViewport.height
			: window.innerHeight;
		if (this.nativeKeyboardFrame) {
			const cssScale = window.innerHeight / this.nativeKeyboardFrame.webViewHeight;
			const nativeVisibleBottom = this.nativeKeyboardFrame.visibleHeight * cssScale;
			// Use the tighter boundary; native and visual values are never subtracted cumulatively.
			visibleBottom = Math.min(visibleBottom, nativeVisibleBottom);
		}
		this.setKeyboardViewport(top, Math.max(0, visibleBottom - top));
	}

	private setKeyboardViewport(top: number, height: number): void {
		this.root.classList.toggle('mobile-ai-sheet-root--compact-keyboard', height < 300);
		this.root.style.top = `${Math.max(0, top)}px`;
		this.root.style.height = `${Math.max(0, height)}px`;
		this.root.style.boxSizing = 'border-box';
		this.panel.style.maxHeight = '100%';
	}
}
