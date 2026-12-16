/*
 * iOS Browser AI entry point.
 *
 * The old implementation mounted a fixed card during page load. This facade
 * keeps the public WriterAiPanel name while exposing Android-style user
 * triggered Assistant and operation sheets.
 */

class WriterAiPanel {
	private readonly assistantPanel: MobileAiAssistantPanel;
	private readonly operationSheet: MobileAiOperationSheet;
	private activeDialog:
		| MobileAiOperationDialog
		| MobileAiArticleGenerateDialog
		| MobileAiTranslateDialog
		| MobileAiFormatBatchDialog
		| MobileAiCalcDialog
		| MobileAiImageDialog
		| MobileAiTypesetDialog
		| null = null;

	private constructor() {
		this.assistantPanel = new MobileAiAssistantPanel();
		this.operationSheet = new MobileAiOperationSheet((entry, closeOrigin) => {
			this.openTask(entry.taskType, closeOrigin);
		});
	}

	static mount(): WriterAiPanel | null {
		if (
			typeof window === 'undefined' ||
			!(window as any).ThisIsTheiOSApp ||
			typeof document === 'undefined' ||
			!document.body
		) {
			return null;
		}
		const existing = (window as any).__coolWriterAiPanel;
		if (existing instanceof WriterAiPanel) {
			return existing;
		}
		const panel = new WriterAiPanel();
		(window as any).__coolWriterAiPanel = panel;
		(window as any).WriterAiPanel = panel;
		return panel;
	}

	openAssistant(): void {
		const findReplace = (window as any).__coolWriterFindReplace;
		if (findReplace && typeof findReplace.close === 'function') {
			findReplace.close();
		}
		this.closeEditPanels();
		// AI助手 and AI功能 are peer surfaces. Opening either one must replace
		// the other; otherwise two full-height sheets remain mounted together.
		this.operationSheet.close();
		this.closeActiveDialog();
		this.assistantPanel.open();
	}

	openOperationSheet(): void {
		this.closeEditPanels();
		this.assistantPanel.close();
		this.closeActiveDialog();
		this.operationSheet.open();
	}

	private closeActiveDialog(): void {
		if (this.activeDialog && typeof (this.activeDialog as any).close === 'function') {
			(this.activeDialog as any).close();
		}
		this.activeDialog = null;
	}

	/**
	 * The edit-mode function panel and the AI sheet both take the bottom of the
	 * screen. Opening AI from that bar has to leave the panel behind instead of
	 * showing two windows at once.
	 */
	private closeEditPanels(): void {
		for (const name of [
			'__coolWriterEditorPanel', '__coolImpressEditorPanel', '__coolCalcEditorPanel',
			'__coolWriterCharPanel', '__coolWriterParaPanel',
		]) {
			const panel = (window as any)[name];
			if (panel && typeof panel.close === 'function') panel.close();
		}
	}

	close(): void {
		this.assistantPanel.close();
		this.operationSheet.close();
		this.closeActiveDialog();
	}

	openTask(taskType: string, closeOrigin?: () => void): void {
		const entry = MobileAiUiCatalog.getEntry(taskType);
		if (!entry || !entry.iosSupport) {
			this.showUnavailable(taskType);
			return;
		}
		if (this.activeDialog && typeof (this.activeDialog as any).close === 'function') {
			(this.activeDialog as any).close();
		}
		if (entry.dialog === 'typeset') {
			const documentType = MobileAiOperationSheet.resolveDocumentType(
				(window as any).MobileNativeDocumentType,
				(window as any).app?.map?.getDocType?.(),
			);
			if (documentType === 'presentation') {
				this.operationSheet.close();
				this.activeDialog = null;
				if (typeof (window as any).postMobileMessage === 'function') {
					(window as any).postMobileMessage('IMPRESS_OPEN_TYPESET');
				}
				return;
			}
		}
		if (entry.dialog === 'translate') {
			this.activeDialog = new MobileAiTranslateDialog();
		} else if (entry.dialog === 'calc') {
			const dialog = new MobileAiCalcDialog(taskType, () => {
				if (this.activeDialog === dialog) {
					this.activeDialog = null;
					closeOrigin?.();
				}
			});
			this.activeDialog = dialog;
		} else if (entry.dialog === 'formatBatch') {
			this.operationSheet.close();
			this.activeDialog = new MobileAiFormatBatchDialog();
		} else if (entry.dialog === 'image') {
			this.activeDialog = new MobileAiImageDialog();
		} else if (entry.dialog === 'typeset') {
			this.activeDialog = new MobileAiTypesetDialog();
		} else if (entry.dialog === 'article') {
			this.activeDialog = new MobileAiArticleGenerateDialog();
		} else if (entry.dialog === 'impressOutline') {
			if (typeof (window as any).postMobileMessage === 'function') {
				(window as any).postMobileMessage('IMPRESS_OPEN_OUTLINE');
			}
			return;
		} else {
			this.activeDialog = new MobileAiOperationDialog(taskType);
		}
		this.activeDialog.open();
	}

	dispose(): void {
		const controller = (window as any).__coolWriterAiController;
		if (controller instanceof WriterAiController) {
			controller.dispose();
		}
		const calcController = (window as any).__coolCalcAiController;
		if (calcController instanceof CalcAiController) {
			calcController.dispose();
		}
		const conversationController = (window as any).__coolMobileAiConversationController;
		if (conversationController instanceof MobileAiConversationController) {
			conversationController.dispose();
		}
		(window as any).__coolWriterAiPanel = undefined;
	}

	private showUnavailable(taskType: string): void {
		const entry = MobileAiUiCatalog.getEntry(taskType);
		const message = entry
			? `${entry.label}：iOS 尚未支持`
			: '此 AI 功能暂未支持';
		const status = document.createElement('div');
		status.textContent = message;
		status.setAttribute('role', 'status');
		status.style.cssText =
			'position:fixed;left:50%;bottom:24px;z-index:10001;transform:translateX(-50%);' +
			'padding:10px 14px;border-radius:8px;background:#303134;color:#fff;';
		document.body.appendChild(status);
		window.setTimeout(() => status.remove(), 2200);
	}
}

if (typeof window !== 'undefined' && (window as any).ThisIsTheiOSApp) {
	const mount = () => {
		if (WriterAiPanel.mount()) {
			return;
		}
		window.setTimeout(mount, 250);
	};
	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', mount, { once: true });
	} else {
		mount();
	}
}
