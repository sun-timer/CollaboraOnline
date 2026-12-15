/* -*- js-indent-level: 8 -*- */
/*
 * MobileNativeDialogRouter - intercept core JSDialog on Android/iOS and delegate to native UI.
 */

interface NativeDialogControl {
	id: string;
	type: string;
	text?: string;
	checked?: boolean;
	enabled?: boolean;
	visible?: boolean;
	hidden?: boolean;
	entries?: any;
	selectedEntries?: any;
	image?: string;
}

interface NativeDialogPayload {
	action: 'show' | 'update' | 'dismiss';
	windowId: number;
	dialogId?: string;
	title?: string;
	text?: string;
	dialogType?: string;
	controls?: NativeDialogControl[];
	responses?: Array<{ id: string; response: number }>;
}

/** Dialog types handled by a dedicated native layout on Android. */
const NATIVE_SPECIFIC_DIALOG_IDS = new Set<string>([
	'DeleteContentsDialog',
	'SpellingDialog',
	'WordCountDialog',
	'ValidationDialog',
	'MacroSelectorDialog',
]);

/** Dialogs that receive jsdialog update messages on the native side. */
const NATIVE_UPDATE_DIALOG_IDS = new Set<string>([
	'SpellingDialog',
	'WordCountDialog',
	'ValidationDialog',
	'MacroSelectorDialog',
]);

class AndroidNativeDialogRouter {
	private activeWindowIds = new Set<number>();
	private activeDialogIds = new Map<number, string>();
	// iOS 自绘的合并单元格面板已经收集过用户选择，core 再弹 MergeCellsDialog 时直接代答。
	private pendingMergeRadio: string | null = null;
	private pendingMergeAt = 0;

	public expectMergeDialog(radioId: string): void {
		this.pendingMergeRadio = radioId;
		this.pendingMergeAt = Date.now();
	}

	private isMergeCellsDialog(msgData: any): boolean {
		if (!msgData || msgData.action || msgData.id === undefined) return false;
		if (msgData.dialogid === 'MergeCellsDialog') return true;
		const controls: NativeDialogControl[] = [];
		this.flattenControls(msgData.children, controls);
		return controls.some((c) => c.id === 'move-cells-radio')
			&& controls.some((c) => c.id === 'ok');
	}

	private answerMergeCellsDialog(msgData: any, radioId: string): void {
		const windowId = msgData.id;
		let response = 1;
		if (Array.isArray(msgData.responses)) {
			const ok = msgData.responses.find((r: any) => r && r.id === 'ok');
			if (ok && typeof ok.response === 'number') response = ok.response;
		}
		const socket = (window as any).app && (window as any).app.socket;
		if (!socket || typeof socket.sendMessage !== 'function') return;
		socket.sendMessage('dialogevent ' + windowId + ' ' + JSON.stringify({
			id: radioId, cmd: 'change', data: 'true', type: 'radiobutton',
		}));
		socket.sendMessage('dialogevent ' + windowId + ' ' + JSON.stringify({
			id: 'ok', cmd: 'click', data: String(response), type: 'responsebutton',
		}));
	}

	private extractControl(child: any): NativeDialogControl | null {
		if (!child || !child.type) {
			return null;
		}
		const type = child.type;
		// messagebox 的错误文本控件（fixedtext/multilineedit）无 id，放空 id 让其进入 controls
		const control: NativeDialogControl = {
			id: child.id || ('_' + type),
			type: type,
		};
		if (child.text !== undefined) {
			control.text = child.text;
		} else if (child.label !== undefined) {
			control.text = child.label;
		}
		if (child.checked !== undefined) {
			control.checked = !!child.checked;
		}
		if (child.enabled !== undefined) {
			control.enabled = child.enabled;
		}
		if (child.visible !== undefined) {
			control.visible = child.visible;
		}
		if (child.hidden !== undefined) {
			control.hidden = child.hidden;
		}
		if (child.entries !== undefined) {
			control.entries = child.entries;
		}
		if (child.selectedEntries !== undefined) {
			control.selectedEntries = child.selectedEntries;
		}
		if (child.image !== undefined) {
			control.image = child.image;
		}
		return control;
	}

	private flattenControls(children: any[] | undefined, out: NativeDialogControl[]): void {
		if (!children) {
			return;
		}
		for (const child of children) {
			if (!child) {
				continue;
			}
			const extracted = this.extractControl(child);
			if (
				extracted &&
				(extracted.type === 'checkbox' ||
					extracted.type === 'radiobutton' ||
					extracted.type === 'fixedtext' ||
					extracted.type === 'label' ||
					extracted.type === 'listbox' ||
					extracted.type === 'combobox' ||
					extracted.type === 'treelistbox' ||
					extracted.type === 'edit' ||
					extracted.type === 'multilineedit' ||
					extracted.type === 'drawingarea' ||
					extracted.type === 'pushbutton' ||
					extracted.type === 'okbutton' ||
					extracted.type === 'cancelbutton' ||
					extracted.type === 'helpbutton')
			) {
				out.push(extracted);
			}
			if (child.children) {
				this.flattenControls(child.children, out);
			}
		}
	}

	private buildPayload(msgData: any, action: 'show' | 'update' | 'dismiss'): NativeDialogPayload {
		const controls: NativeDialogControl[] = [];
		if (action === 'update' && msgData.control) {
			const extracted = this.extractControl(msgData.control);
			if (extracted) {
				controls.push(extracted);
			}
		} else {
			this.flattenControls(msgData.children, controls);
		}
		const dialogId =
			msgData.dialogid || this.activeDialogIds.get(msgData.id) || '';
		return {
			action: action,
			windowId: msgData.id,
			dialogId: dialogId,
			title: msgData.title || msgData.text || '',
			text: msgData.text || '',
			dialogType: msgData.type,
			controls: controls,
			responses: msgData.responses,
		};
	}

	private isMobileApp(): boolean {
		return !!(window.ThisIsTheAndroidApp || window.ThisIsTheiOSApp);
	}

	private isCalcDocument(): boolean {
		const map = (window as any).app && (window as any).app.map;
		return !!(map && typeof map.getDocType === 'function' && map.getDocType() === 'spreadsheet');
	}

	private closeMobileWizard(): void {
		const map = (window as any).app && (window as any).app.map;
		if (map && typeof map.fire === 'function') {
			map.fire('closemobilewizard');
		}
	}

	private payloadLooksLikeValidationDialog(msgData: any): boolean {
		if (!msgData || !window.ThisIsTheiOSApp || !this.isCalcDocument()) {
			return false;
		}
		const controls: NativeDialogControl[] = [];
		this.flattenControls(msgData.children, controls);
		return controls.some(
			(c) =>
				c.id === 'allow' ||
				c.id === 'minlist' ||
				c.id === 'actionCB' ||
				c.id === 'tabcontrol',
		);
	}

	private inferIosCalcDialogId(msgData: any): string | null {
		if (!window.ThisIsTheiOSApp || !this.isCalcDocument() || !msgData) {
			return null;
		}
		if (msgData.dialogid) {
			return msgData.dialogid;
		}
		if (msgData.id === 'HyperlinkDialog') {
			return 'HyperlinkDialog';
		}
		if (msgData.id === 'MacroSelectorDialog') {
			return 'MacroSelectorDialog';
		}
		if (this.payloadLooksLikeValidationDialog(msgData)) {
			return 'ValidationDialog';
		}
		return null;
	}

	private handlesDialogOnThisPlatform(dialogId: string): boolean {
		if (window.ThisIsTheAndroidApp) {
			return NATIVE_SPECIFIC_DIALOG_IDS.has(dialogId);
		}
		if (window.ThisIsTheiOSApp) {
			if (dialogId === 'ValidationDialog' || dialogId === 'MacroSelectorDialog') {
				return true;
			}
			if (dialogId === 'HyperlinkDialog' && this.isCalcDocument()) {
				return true;
			}
			return dialogId === 'WordCountDialog' || dialogId === 'SpellingDialog';
		}
		return false;
	}

	private postPayload(payload: NativeDialogPayload): void {
		if (window.ThisIsTheiOSApp) {
			const dialogId =
				payload.dialogId || this.activeDialogIds.get(payload.windowId) || '';
			if (dialogId === 'WordCountDialog') {
				WriterWordCountSheet.handlePayload(payload as WriterWordCountPayload);
			} else if (dialogId === 'SpellingDialog') {
				WriterSpellingSheet.handlePayload(payload as WriterSpellingPayload);
			} else if (dialogId === 'ValidationDialog') {
				if (payload.action === 'update') {
					if (
						typeof CalcEditorValidationBridge !== 'undefined' &&
						CalcEditorValidationBridge.isPending()
					) {
						return;
					}
					return;
				}
				if (payload.action === 'dismiss') {
					this.unregister(payload.windowId);
					return;
				}
				if (
					typeof CalcEditorValidationBridge !== 'undefined' &&
					CalcEditorValidationBridge.isPending()
				) {
					CalcEditorValidationBridge.handlePayload(payload);
				} else if (typeof CalcEditorValidationBridge !== 'undefined') {
					CalcEditorValidationBridge.dismissWindow(payload.windowId);
					this.unregister(payload.windowId);
					this.closeMobileWizard();
					if (
						typeof CalcEditorPanel !== 'undefined' &&
						CalcEditorPanel.openDataValidation()
					) {
						return;
					}
				}
			} else if (dialogId === 'MacroSelectorDialog') {
				if (payload.action === 'update') {
					if (
						typeof CalcEditorValidationBridge !== 'undefined' &&
						CalcEditorValidationBridge.isHarvestPending()
					) {
						CalcEditorValidationBridge.handleMacroPayload(payload);
					}
					return;
				}
				if (payload.action === 'dismiss') {
					this.unregister(payload.windowId);
					return;
				}
				if (
					typeof CalcEditorValidationBridge !== 'undefined' &&
					CalcEditorValidationBridge.isHarvestPending()
				) {
					CalcEditorValidationBridge.handleMacroPayload(payload);
				} else if (typeof CalcEditorValidationBridge !== 'undefined') {
					CalcEditorValidationBridge.dismissWindow(payload.windowId);
					this.unregister(payload.windowId);
				}
			} else if (dialogId === 'HyperlinkDialog') {
				if (payload.action === 'update' || payload.action === 'dismiss') {
					if (payload.action === 'dismiss') {
						this.unregister(payload.windowId);
					}
					return;
				}
				if (typeof CalcEditorValidationBridge !== 'undefined') {
					CalcEditorValidationBridge.dismissWindow(payload.windowId);
				}
				this.unregister(payload.windowId);
				this.closeMobileWizard();
				if (typeof CalcEditorPanel !== 'undefined') {
					CalcEditorPanel.openInsertHyperlink();
				}
			}
			return;
		}
		if (!window.ThisIsTheAndroidApp || typeof window.postMobileMessage !== 'function') {
			return;
		}
		window.postMobileMessage('JSDIALOG ' + JSON.stringify(payload));
	}

	private forwardsUpdates(dialogId: string): boolean {
		return NATIVE_UPDATE_DIALOG_IDS.has(dialogId);
	}

	public shouldIntercept(msgData: any): boolean {
		if (!this.isMobileApp() || !msgData || msgData.id === undefined) {
			return false;
		}
		if (window.ThisIsTheiOSApp && this.pendingMergeRadio
			&& Date.now() - this.pendingMergeAt < 5000
			&& this.isMergeCellsDialog(msgData)) {
			return true;
		}
		if (msgData.action === 'close') {
			return this.activeWindowIds.has(msgData.id);
		}
		if (msgData.action === 'update') {
			const dialogId = this.activeDialogIds.get(msgData.id) || '';
			return this.activeWindowIds.has(msgData.id) && this.forwardsUpdates(dialogId);
		}
		if (msgData.action) {
			return this.activeWindowIds.has(msgData.id);
		}
		if (msgData.type === 'messagebox') {
			if (window.ThisIsTheAndroidApp) {
				return true;
			}
			if (window.ThisIsTheiOSApp && WriterSpellingSheet.shouldInterceptMessagebox(msgData)) {
				return true;
			}
			return false;
		}
		if (msgData.dialogid && this.handlesDialogOnThisPlatform(msgData.dialogid)) {
			return true;
		}
		const inferred = this.inferIosCalcDialogId(msgData);
		if (inferred && this.handlesDialogOnThisPlatform(inferred)) {
			return true;
		}
		return false;
	}

	public tryIntercept(msgData: any): boolean {
		if (!this.shouldIntercept(msgData)) {
			return false;
		}

		if (msgData.type === 'messagebox' && window.ThisIsTheiOSApp) {
			return WriterSpellingSheet.handleMessagebox(msgData);
		}

		if (window.ThisIsTheiOSApp && this.pendingMergeRadio
			&& Date.now() - this.pendingMergeAt < 5000
			&& this.isMergeCellsDialog(msgData)) {
			const radioId = this.pendingMergeRadio;
			this.pendingMergeRadio = null;
			this.answerMergeCellsDialog(msgData, radioId);
			return true;
		}

		if (msgData.action === 'close') {
			this.activeWindowIds.delete(msgData.id);
			this.activeDialogIds.delete(msgData.id);
			this.postPayload(this.buildPayload(msgData, 'dismiss'));
			return true;
		}

		if (msgData.action === 'update') {
			this.postPayload(this.buildPayload(msgData, 'update'));
			return true;
		}

		if (msgData.action) {
			// other actions for an already-native dialog: swallow
			return this.activeWindowIds.has(msgData.id);
		}

		this.activeWindowIds.add(msgData.id);
		const inferredDialogId = this.inferIosCalcDialogId(msgData);
		if (!msgData.dialogid && inferredDialogId) {
			msgData.dialogid = inferredDialogId;
		}
		if (msgData.dialogid) {
			this.activeDialogIds.set(msgData.id, msgData.dialogid);
		}
		this.postPayload(this.buildPayload(msgData, 'show'));
		window.app.console.log(
			'AndroidNativeDialogRouter: intercept dialogId=' +
				msgData.dialogid +
				' windowId=' +
				msgData.id +
				' type=' +
				msgData.type,
		);
		return true;
	}

	public unregister(windowId: number): void {
		this.activeWindowIds.delete(windowId);
		this.activeDialogIds.delete(windowId);
	}
}

const androidNativeDialogRouter = new AndroidNativeDialogRouter();
window.AndroidNativeDialogRouter = androidNativeDialogRouter;
