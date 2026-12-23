/*
 * Local format-batch sheet (no AI network).
 *
 * Reads the current text selection through the shared browser bridges,
 * applies the checked FormatBatchProcessor rules, and replaces the
 * selection via the LOKit paste path (same adapter as AI results).
 */

class MobileAiFormatBatchDialog {
	private readonly sheet: MobileAiSheet;
	private readonly rules: boolean[];
	private readonly applyButton: HTMLButtonElement;
	private readonly status: HTMLDivElement;
	private applying = false;
	private closed = false;

	constructor() {
		this.rules = new Array(FormatBatchProcessor.RULE_COUNT).fill(false);
		this.sheet = new MobileAiSheet({
			title: '格式批量处理',
			presentation: 'writer',
			taskType: 'format_batch',
			onClose: () => { this.closed = true; },
		});
		const iosPpt = (window as any).ThisIsTheiOSApp &&
			MobileDocTheme.kindForDocType((window as any).MobileNativeDocumentType ||
				(window as any).app?.map?.getDocType?.()) === 'impress';
		const content = document.createElement('div');
		content.className = 'mobile-ai-task-dialog';
		if (iosPpt) content.classList.add('mobile-ai-ppt-batch');

		FormatBatchProcessor.RULE_LABELS.forEach((label, index) => {
			const row = document.createElement('label');
			row.className = 'mobile-ai-task-dialog__rule-row';
			if (iosPpt && index === FormatBatchProcessor.RULE_REMOVE_HYPERLINK)
				label = '消除超链接识别';
			const box = document.createElement('input');
			box.type = 'checkbox';
			box.setAttribute('aria-label', label);
			box.onchange = () => {
				this.rules[index] = box.checked;
				this.updateApplyEnabled();
			};
			const text = document.createElement('span');
			text.textContent = label;
			row.appendChild(box);
			row.appendChild(text);
			content.appendChild(row);
		});

		this.applyButton = document.createElement('button');
		this.applyButton.type = 'button';
		this.applyButton.className =
			'mobile-ai-task-dialog__btn mobile-ai-task-dialog__btn--primary';
		this.applyButton.textContent = iosPpt ? '开始执行' : '应用';
		this.applyButton.disabled = true;
		this.applyButton.onclick = () => {
			void this.apply();
		};
		content.appendChild(this.applyButton);

		this.status = document.createElement('div');
		this.status.className = 'mobile-ai-task-dialog__status';
		this.status.setAttribute('role', 'status');
		content.appendChild(this.status);

		this.sheet.setBody(content);
	}

	open(): void {
		this.closed = false;
		this.sheet.open();
	}

	close(): void {
		this.closed = true;
		this.sheet.close();
	}

	private updateApplyEnabled(): void {
		this.applyButton.disabled = this.applying || !this.rules.some((enabled) => enabled);
	}

	private async apply(): Promise<void> {
		if (this.applying || !this.rules.some(Boolean)) return;
		this.applying = true;
		this.applyButton.disabled = true;
		this.status.textContent = '';
		const bridge = MobileAiBridge.getInstance();
		const session = NativeBridge.getInstance().getDocumentSessionId();
		try {
			const selection = await bridge.getSelectedTextAsync(true);
			if (this.closed || session !== NativeBridge.getInstance().getDocumentSessionId()) return;
			if (!selection) { this.status.textContent = '请先选择要处理的文字'; return; }
			const processed = FormatBatchProcessor.process(selection, this.rules);
			if (processed === selection) { this.status.textContent = '所选内容无需修改'; return; }
			const clip = (window as any).app?.map?._clip;
			if (!processed || !clip || typeof clip.pastePlainText !== 'function' ||
				clip.pastePlainText(processed) !== true) {
				this.status.textContent = '无法写入文档'; return;
			}
			this.status.textContent = '已提交处理结果';
		} catch (_error) {
			this.status.textContent = '应用失败';
		} finally {
			this.applying = false;
			this.updateApplyEnabled();
		}
	}

	private getSelectedText(): string {
		try {
			const docLayer = (window as any).app?.map?._docLayer;
			if (
				docLayer &&
				typeof docLayer._selectedTextContent === 'string' &&
				docLayer._selectedTextContent
			) {
				return docLayer._selectedTextContent;
			}
			const clip = (window as any).app?.map?._clip;
			if (
				clip &&
				typeof clip._selectionPlainTextContent === 'string' &&
				clip._selectionPlainTextContent
			) {
				return clip._selectionPlainTextContent;
			}
		} catch (_error) {
			// Selection is best effort and must not break document editing.
		}
		return '';
	}
}

if (typeof window !== 'undefined') {
	(window as any).MobileAiFormatBatchDialog = MobileAiFormatBatchDialog;
}
