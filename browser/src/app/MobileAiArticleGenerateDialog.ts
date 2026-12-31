/*
 * Android lolib_wai_article_dialog — category → subtype → dynamic fields.
 */

/** Visible words of the generated HTML, with paragraph breaks kept as newlines. */
function visibleTextForTyping(html: string): string {
	const holder = document.createElement('div');
	holder.innerHTML = html;
	const walk = (node: Node): string => {
		if (node.nodeType === Node.TEXT_NODE) {
			return node.textContent || '';
		}
		if (node.nodeType !== Node.ELEMENT_NODE) {
			return '';
		}
		const el = node as HTMLElement;
		if (el.tagName === 'BR') {
			return '\n';
		}
		let inner = '';
		el.childNodes.forEach((child) => {
			inner += walk(child);
		});
		if (el.tagName === 'P' || el.tagName === 'LI' || /^H[1-6]$/.test(el.tagName)) {
			const line = inner.trim();
			return line ? line + '\n' : '';
		}
		return inner;
	};
	return walk(holder).replace(/\n{3,}/g, '\n\n').trim();
}

class MobileAiArticleGenerateDialog {
	private readonly controller: WriterAiController;
	private readonly sheet: MobileAiSheet;
	private readonly root: HTMLDivElement;
	private readonly setupGroup: HTMLDivElement;
	private readonly categoryCard: HTMLButtonElement;
	private readonly categoryLabel: HTMLSpanElement;
	private readonly subTypeCard: HTMLButtonElement;
	private readonly subTypeLabel: HTMLSpanElement;
	private readonly hintBar: HTMLParagraphElement;
	private readonly formScroll: HTMLDivElement;
	private readonly formContainer: HTMLDivElement;
	private readonly ctaBar: HTMLDivElement;
	private readonly formGenerateBtn: HTMLButtonElement;
	private readonly resultBar: HTMLDivElement;
	private readonly resultGroup: HTMLDivElement;
	private readonly resultPreview: HTMLDivElement;
	private readonly copyRow: HTMLButtonElement;
	private readonly regenerateBtn: HTMLButtonElement;
	private readonly insertBtn: HTMLButtonElement;
	private readonly status: HTMLDivElement;
	private readonly fieldInputs: HTMLInputElement[] = [];
	private readonly unsubscribe: () => void;
	private category: string | null = null;
	private template: WriterAiArticleTemplate | null = null;
	private stage: 'select' | 'form' | 'result' = 'select';
	private disposed = false;

	constructor() {
		this.controller = WriterAiController.getInstance();
		this.sheet = new MobileAiSheet({
			title: '文案生成',
			presentation: 'writer',
			taskType: 'article_generate',
			keyboardAvoidance: () => !!(window as any).ThisIsTheiOSApp,
			onClose: () => this.dispose(),
		});
		this.root = document.createElement('div');
		this.root.className = 'mobile-ai-article-dialog';

		this.setupGroup = document.createElement('div');
		this.setupGroup.className = 'mobile-ai-article-dialog__setup';

		this.categoryCard = MobileAiTaskDialogLayout.selectCard('选择文案类型', () =>
			this.openCategoryPicker(),
		);
		this.categoryLabel = this.categoryCard.querySelector(
			'.mobile-ai-task-dialog__select-card-label',
		) as HTMLSpanElement;
		this.setupGroup.appendChild(this.categoryCard);

		this.subTypeCard = MobileAiTaskDialogLayout.selectCard('选择文案子类', () =>
			this.openSubTypePicker(),
		);
		this.subTypeCard.hidden = true;
		this.subTypeLabel = this.subTypeCard.querySelector(
			'.mobile-ai-task-dialog__select-card-label',
		) as HTMLSpanElement;
		this.setupGroup.appendChild(this.subTypeCard);
		if ((window as any).ThisIsTheiOSApp) {
			for (const card of [this.categoryCard, this.subTypeCard]) {
				card.dataset.iosAiPicker = '';
				card.setAttribute('aria-expanded', 'false');
			}
		}

		this.hintBar = document.createElement('p');
		this.hintBar.className = 'mobile-ai-article-dialog__hint';
		this.hintBar.textContent = '请选择文案类型后,进行文案生成';
		this.setupGroup.appendChild(this.hintBar);

		this.formScroll = document.createElement('div');
		this.formScroll.className = 'mobile-ai-article-dialog__form-scroll';
		this.formScroll.hidden = true;
		this.formContainer = document.createElement('div');
		this.formContainer.className = 'mobile-ai-article-dialog__form-fields';
		this.formScroll.appendChild(this.formContainer);
		this.setupGroup.appendChild(this.formScroll);

		this.root.appendChild(this.setupGroup);

		this.resultGroup = document.createElement('div');
		this.resultGroup.className = 'mobile-ai-article-dialog__result-group';
		this.resultGroup.hidden = true;
		const resultBox = document.createElement('div');
		resultBox.className = 'mobile-ai-task-dialog__result';
		this.resultPreview = document.createElement('div');
		this.resultPreview.className = 'mobile-ai-task-dialog__result-body';
		this.resultPreview.setAttribute('aria-live', 'polite');
		resultBox.appendChild(this.resultPreview);
		this.resultGroup.appendChild(resultBox);

		this.copyRow = document.createElement('button');
		this.copyRow.type = 'button';
		this.copyRow.className = 'mobile-ai-task-dialog__copy-row';
		this.copyRow.hidden = true;
		this.copyRow.innerHTML =
			'<span class="mobile-ai-task-dialog__copy-icon" aria-hidden="true"></span><span>复制</span>';
		this.copyRow.onclick = () => this.controller.copy();
		this.resultGroup.appendChild(this.copyRow);

		this.root.appendChild(this.resultGroup);

		this.ctaBar = document.createElement('div');
		this.ctaBar.className = 'mobile-ai-article-dialog__cta-bar';
		this.ctaBar.hidden = true;
		this.formGenerateBtn = document.createElement('button');
		this.formGenerateBtn.type = 'button';
		this.formGenerateBtn.className =
			'mobile-ai-task-dialog__btn mobile-ai-task-dialog__btn--primary';
		this.formGenerateBtn.textContent = '开始生成';
		if ((window as any).ThisIsTheiOSApp) {
			const icon = document.createElement('img');
			icon.src = 'images/ios-ai-generate.svg';
			icon.alt = '';
			icon.width = icon.height = 20;
			this.formGenerateBtn.prepend(icon);
		}
		this.formGenerateBtn.onclick = () => this.startGeneration();
		this.ctaBar.appendChild(this.formGenerateBtn);
		this.root.appendChild(this.ctaBar);

		this.resultBar = document.createElement('div');
		this.resultBar.className = 'mobile-ai-task-dialog__result-bar';
		this.resultBar.hidden = true;
		this.regenerateBtn = document.createElement('button');
		this.regenerateBtn.type = 'button';
		this.regenerateBtn.className =
			'mobile-ai-task-dialog__btn mobile-ai-task-dialog__btn--secondary';
		this.regenerateBtn.textContent = '重新生成';
		this.regenerateBtn.onclick = () => {
			if (this.template) {
				this.setStage('form');
			}
		};
		this.resultBar.appendChild(this.regenerateBtn);
		this.insertBtn = document.createElement('button');
		this.insertBtn.type = 'button';
		this.insertBtn.className =
			'mobile-ai-task-dialog__btn mobile-ai-task-dialog__btn--primary';
		this.insertBtn.textContent = '插入文档';
		this.insertBtn.onclick = async () => {
			const preview = this.controller.getState().preview || '';
			const html = MobileAiResultRenderer.toHtml(preview);
			const iosWriter =
				!!(window as any).ThisIsTheiOSApp &&
				(window as any).app?.map?.getDocType?.() === 'text';
			if (iosWriter) {
				// Visible words go through the hidden field, same as typing.
				// HTML paste leaves the field empty, so a held delete stops.
				const typed = visibleTextForTyping(html) || preview.trim();
				if (this.controller.insertPreviewByTyping(typed)) {
					if (!this.disposed) this.close();
				} else {
					this.status.textContent = '未能写入文档，请重试';
				}
				return;
			}
			if ((window as any).ThisIsTheiOSApp) {
				if (await this.controller.acceptAsync(html) && !this.disposed) this.close();
			} else {
				this.controller.accept(html);
			}
		};
		this.resultBar.appendChild(this.insertBtn);
		this.root.appendChild(this.resultBar);

		this.status = document.createElement('div');
		this.status.className = 'mobile-ai-task-dialog__status';
		this.status.setAttribute('role', 'status');
		this.root.appendChild(this.status);

		this.sheet.setBody(this.root);
		this.unsubscribe = this.controller.subscribe(() => this.render());
		this.setStage('select');
	}

	open(): void {
		this.controller.resetPreview();
		this.sheet.open();
		this.render();
	}

	close(): void {
		this.sheet.close();
		this.dispose();
	}

	private dispose(): void {
		if (this.disposed) return;
		this.disposed = true;
		if (this.controller.getState().state !== 'accepted') this.controller.cancel();
		MobileAiWaiDropdown.dismiss();
		this.unsubscribe();
	}

	private openCategoryPicker(): void {
		const categories = WriterAiArticleRegistry.getCategories();
		let selectedIndex = 0;
		if (this.category) {
			const idx = categories.indexOf(this.category);
			if (idx >= 0) {
				selectedIndex = idx;
			}
		}
		MobileAiWaiDropdown.show({
			anchor: this.categoryCard,
			labels: categories,
			selectedIndex,
			onPick: (index) => {
				this.category = categories[index];
				this.categoryLabel.textContent = this.category;
				this.template = null;
				this.subTypeLabel.textContent = '选择文案子类';
				this.subTypeCard.hidden = false;
				this.setStage('select');
			},
		});
	}

	private openSubTypePicker(): void {
		if (!this.category) {
			this.status.textContent = '请先选择分类';
			return;
		}
		const templates = WriterAiArticleRegistry.getByCategory(this.category);
		if (!templates.length) {
			return;
		}
		const labels = templates.map((item) => item.subTypeLabel);
		let selectedIndex = 0;
		if (this.template) {
			const idx = templates.findIndex((t) => t.key === this.template?.key);
			if (idx >= 0) {
				selectedIndex = idx;
			}
		}
		MobileAiWaiDropdown.show({
			anchor: this.subTypeCard,
			labels,
			selectedIndex,
			onPick: (index) => {
				this.template = templates[index];
				this.subTypeLabel.textContent = this.template.subTypeLabel;
				this.renderForm(this.template);
			},
		});
	}

	private renderForm(template: WriterAiArticleTemplate): void {
		this.formContainer.replaceChildren();
		this.fieldInputs.length = 0;
		template.variables.forEach((variable, index) => {
			const fieldLabel = document.createElement('span');
			fieldLabel.className = 'mobile-ai-article-dialog__field-label';
			fieldLabel.textContent = variable.label;
			if (index > 0) {
				fieldLabel.classList.add('mobile-ai-article-dialog__field-label--spaced');
			}
			this.formContainer.appendChild(fieldLabel);
			const input = MobileAiTaskDialogLayout.fieldInput(
				variable.hint,
				variable.label,
			);
			this.formContainer.appendChild(input);
			this.fieldInputs.push(input);
		});
		this.setStage('form');
	}

	private startGeneration(): void {
		if (!this.template) {
			this.status.textContent = '请先选择文案类型';
			return;
		}
		const values = this.fieldInputs.map((input) => input.value.trim());
		this.controller.request(
			'article_generate',
			{
				template: this.template.key,
				variables: values,
			},
			'',
		);
		this.setStage('result');
	}

	private setStage(stage: 'select' | 'form' | 'result'): void {
		this.stage = stage;
		const select = stage === 'select';
		const form = stage === 'form';
		const result = stage === 'result';
		this.setupGroup.hidden = result;
		this.hintBar.hidden = !select;
		this.formScroll.hidden = !form;
		this.ctaBar.hidden = !form;
		const showSubType = !result && this.category !== null && (select || form);
		this.subTypeCard.hidden = !showSubType;
		this.resultGroup.hidden = !result;
		this.copyRow.hidden = !result;
		this.resultBar.hidden = !result;
	}

	private render(): void {
		const state = this.controller.getState();
		if (this.stage === 'result' || state.state === 'loading' || state.state === 'streaming') {
			MobileAiResultRenderer.renderInto(this.resultPreview, state.preview);
		}
		const active = state.state === 'loading' || state.state === 'streaming' || state.state === 'inserting';
		const ready = state.state === 'ready' && !!state.preview;
		if (active && this.stage !== 'result') {
			this.setStage('result');
		}
		this.formGenerateBtn.disabled = active;
		this.copyRow.disabled = !ready;
		this.regenerateBtn.disabled = active;
		this.insertBtn.disabled = !ready;
		this.status.textContent =
			state.error ||
			state.warning ||
			(active
				? state.state === 'streaming'
					? 'AI 正在输出…'
					: 'AI 正在生成…'
				: ready && this.stage === 'result'
					? '生成完成'
					: '');
	}
}
