/*
 * Impress insert-hyperlink dialog (iOS).
 *
 * Full-page secondary panel aligned with design 258:11898.
 */

class ImpressEditorHyperlinkDialog {
	private readonly sheet: { open(): void; close(): void };
	private readonly controller: WriterEditorController;
	private readonly textInput: HTMLInputElement;
	private readonly urlInput: HTMLInputElement;
	private readonly nameInput: HTMLInputElement;
	private readonly urlLabel: HTMLLabelElement;
	private readonly urlWrap: HTMLDivElement;
	private readonly targetWrap: HTMLDivElement;
	private readonly targetSelect: HTMLSelectElement;
	private readonly textWrap: HTMLDivElement;
	private readonly subjectInput: HTMLInputElement;
	private readonly bodyInput: HTMLInputElement;
	private readonly subjectWrap: HTMLDivElement;
	private readonly bodyWrap: HTMLDivElement;
	private readonly status: HTMLDivElement;
	private readonly internetTab: HTMLButtonElement;
	private readonly mailTab: HTMLButtonElement;
	private readonly documentTab: HTMLButtonElement;
	private mode: 'internet' | 'mail' | 'document' = 'internet';

	constructor(
		controller: WriterEditorController,
		host?: WriterEditorInlineSubpageHost,
	) {
		this.controller = controller;

		const content = document.createElement('div');
		content.className = 'impress-hyperlink';

		const tabs = document.createElement('div');
		tabs.className = 'impress-hyperlink__tabs';
		this.internetTab = this.modeButton('互联网', 'internet');
		this.mailTab = this.modeButton('邮件', 'mail');
		this.documentTab = this.modeButton('文档', 'document');
		tabs.appendChild(this.internetTab);
		tabs.appendChild(this.mailTab);
		tabs.appendChild(this.documentTab);
		content.appendChild(tabs);

		this.textInput = this.field('文本', '输入内容');
		this.urlInput = this.field('链接', '输入内容');
		this.nameInput = this.field('姓名', '输入内容');
		const urlWrap = this.wrapField('链接', this.urlInput);
		this.urlWrap = urlWrap;
		this.urlLabel = urlWrap.querySelector('label') as HTMLLabelElement;
		this.textWrap = this.wrapField('文本', this.textInput);
		this.subjectInput = this.field('主题', '输入内容');
		this.bodyInput = this.field('正文', '输入内容');
		this.subjectWrap = this.wrapField('主题', this.subjectInput);
		this.bodyWrap = this.wrapField('正文', this.bodyInput);
		this.targetWrap = document.createElement('div');
		this.targetWrap.className = 'impress-hyperlink__field';
		const targetLabel = document.createElement('label');
		targetLabel.className = 'impress-hyperlink__label';
		targetLabel.textContent = '目标幻灯片';
		this.targetSelect = document.createElement('select');
		this.targetSelect.className = 'impress-hyperlink__input';
		this.targetSelect.setAttribute('aria-label', '目标幻灯片');
		this.targetWrap.appendChild(targetLabel);
		this.targetWrap.appendChild(this.targetSelect);
		content.appendChild(this.targetWrap);
		content.appendChild(this.textWrap);
		content.appendChild(urlWrap);
		content.appendChild(this.subjectWrap);
		content.appendChild(this.bodyWrap);
		content.appendChild(this.wrapField('姓名', this.nameInput));

		const insert = document.createElement('button');
		insert.type = 'button';
		insert.className = 'impress-hyperlink__submit';
		insert.style.cssText = 'width:100%;min-height:44px;margin-top:4px;border:0;border-radius:22px;background:#fa6800;color:#fff;font:inherit;font-size:17px;';
		insert.textContent = '添加';
		insert.setAttribute('aria-label', '添加超链接');
		insert.onclick = () => this.insert();
		content.appendChild(insert);
		this.status = document.createElement('div');
		this.status.setAttribute('role', 'status');
		this.status.setAttribute('aria-live', 'polite');
		content.appendChild(this.status);

		this.sheet = writerEditorMountSubpageDialog('超链接', content, host);
	}

	open(): void {
		this.textInput.value = this.controller.getSelectedText() || '';
		this.urlInput.value = '';
		this.nameInput.value = '';
		this.subjectInput.value = '';
		this.bodyInput.value = '';
		this.refreshSlideTargets();
		this.setMode('internet');
		this.sheet.open();
		this.urlInput.focus();
	}

	close(): void {
		this.sheet.close();
	}

	private modeButton(
		label: string,
		mode: 'internet' | 'mail' | 'document',
	): HTMLButtonElement {
		const button = document.createElement('button');
		button.type = 'button';
		button.textContent = label;
		button.setAttribute('aria-label', label);
		button.dataset.mode = mode;
		button.className = 'impress-hyperlink__tab';
		button.style.cssText = 'flex:1;min-height:36px;border:0;border-radius:8px;background:transparent;font:inherit;font-size:16px;color:#6a6a6a;';
		button.onclick = () => this.setMode(mode);
		return button;
	}

	private setMode(mode: 'internet' | 'mail' | 'document'): void {
		this.mode = mode;
		this.status.textContent = '';
		this.textWrap.style.display = mode === 'mail' ? 'none' : '';
		this.urlWrap.style.display = mode === 'document' ? 'none' : '';
		this.targetWrap.style.display = mode === 'document' ? '' : 'none';
		this.subjectWrap.style.display = mode === 'mail' ? '' : 'none';
		this.bodyWrap.style.display = mode === 'mail' ? '' : 'none';
		this.urlLabel.textContent =
			mode === 'mail' ? '收件人' : mode === 'document' ? '文档' : '链接';
		this.urlInput.placeholder =
			mode === 'mail'
				? 'name@example.com'
				: mode === 'document'
					? '文档地址'
					: '输入内容';
		this.urlInput.setAttribute('aria-label', this.urlLabel.textContent || '链接');
		this.internetTab.classList.toggle('impress-hyperlink__tab--active', mode === 'internet');
		this.mailTab.classList.toggle('impress-hyperlink__tab--active', mode === 'mail');
		this.documentTab.classList.toggle('impress-hyperlink__tab--active', mode === 'document');
		for (const tab of [this.internetTab, this.mailTab, this.documentTab]) {
			const active = tab.dataset.mode === mode;
			tab.style.background = active ? '#fff' : 'transparent';
			tab.style.color = active ? '#101010' : '#6a6a6a';
			tab.style.fontWeight = active ? '500' : '400';
		}
		this.internetTab.setAttribute('aria-pressed', String(mode === 'internet'));
		this.mailTab.setAttribute('aria-pressed', String(mode === 'mail'));
		this.documentTab.setAttribute('aria-pressed', String(mode === 'document'));
	}

	private refreshSlideTargets(): void {
		this.targetSelect.replaceChildren();
		const placeholder = document.createElement('option');
		placeholder.value = '';
		placeholder.textContent = '请选择幻灯片';
		this.targetSelect.appendChild(placeholder);
		const parts = (window as any).app?.impress?.partList;
		if (!Array.isArray(parts)) return;
		parts.forEach((part: any) => {
			if (typeof part?.name !== 'string' || !part.name) return;
			const option = document.createElement('option');
			option.value = part.name;
			option.textContent = part.name;
			this.targetSelect.appendChild(option);
		});
	}

	private field(label: string, placeholder: string): HTMLInputElement {
		const input = document.createElement('input');
		input.type = 'text';
		input.placeholder = placeholder;
		input.setAttribute('aria-label', label);
		input.className = 'impress-hyperlink__input';
		return input;
	}

	private wrapField(
		labelText: string,
		input: HTMLInputElement,
	): HTMLDivElement {
		const wrap = document.createElement('div');
		wrap.className = 'impress-hyperlink__field';
		const label = document.createElement('label');
		label.textContent = labelText;
		label.className = 'impress-hyperlink__label';
		wrap.appendChild(label);
		wrap.appendChild(input);
		return wrap;
	}

	private insert(): void {
		if (this.mode === 'document') {
			const target = this.targetSelect.value;
			if (!target) {
				this.status.textContent = '请选择目标幻灯片';
				return;
			}
			this.controller.insertHyperlink(this.textInput.value || this.nameInput.value || target, '#' + target);
			this.sheet.close();
			return;
		}
		let url = this.urlInput.value.trim();
		if (!url) {
			this.status.textContent = this.mode === 'mail' ? '请输入收件人' : '请输入链接';
			return;
		}
		if (this.mode === 'mail') {
			if (url.toLowerCase().indexOf('mailto:') !== 0) {
				url = 'mailto:' + url;
			}
			const params: string[] = [];
			if (this.subjectInput.value) {
				params.push('subject=' + encodeURIComponent(this.subjectInput.value));
			}
			if (this.bodyInput.value) {
				params.push('body=' + encodeURIComponent(this.bodyInput.value));
			}
			if (params.length) url += (url.indexOf('?') < 0 ? '?' : '&') + params.join('&');
		} else if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(url)) {
			url = 'https://' + url;
		}
		const displayText = this.mode === 'mail'
			? this.nameInput.value || this.urlInput.value
			: this.textInput.value || this.nameInput.value;
		this.controller.insertHyperlink(displayText, url);
		this.sheet.close();
	}
}
