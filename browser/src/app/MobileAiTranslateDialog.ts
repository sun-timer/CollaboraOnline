/*
 * Android-style translation dialog with editable source and language swap.
 */

class MobileAiTranslateDialog {
	private static readonly LANGUAGE_LABELS: { [key: string]: string } = {
		auto: '自动识别',
		zh: '中文',
		en: 'English',
		ja: '日本語',
		ko: '한국어',
		fr: 'Français',
		de: 'Deutsch',
		es: 'Español',
		ru: 'Русский',
	};
	private readonly controller: WriterAiController;
	private readonly sheet: MobileAiSheet;
	private readonly layout: MobileAiTaskDialogControls;
	private readonly sourceLanguageButton: HTMLButtonElement;
	private readonly targetLanguageButton: HTMLButtonElement;
	private readonly resultPlaceholder: HTMLDivElement;
	private sourceLanguageValue = 'auto';
	private targetLanguageValue = 'zh';
	private readonly sourceText: HTMLTextAreaElement;
	private readonly unsubscribe: () => void;
	private disposed = false;

	constructor() {
		this.controller = WriterAiController.getInstance();
		this.layout = MobileAiTaskDialogLayout.create({
			generateLabel: '开始翻译',
			keepInputOnResult: true,
		});
		this.sheet = new MobileAiSheet({
			title: 'AI 翻译',
			presentation: 'writer',
			taskType: 'translate',
			keyboardAvoidance: () => !!(window as any).ThisIsTheiOSApp,
			onClose: () => this.dispose(),
		});

		const languageRow = document.createElement('div');
		languageRow.className = 'mobile-ai-task-dialog__lang-row';
		this.sourceLanguageButton = this.createLanguageButton('源语言', false);
		this.targetLanguageButton = this.createLanguageButton('目标语言', true);
		const swapButton = document.createElement('button');
		swapButton.type = 'button';
		swapButton.className = 'mobile-ai-task-dialog__lang-swap';
		swapButton.setAttribute('aria-label', '交换');
		swapButton.innerHTML =
			'<svg viewBox="0 0 24 24" width="24" height="24" fill="none" aria-hidden="true">' +
			'<path d="M19 8a8 8 0 0 0-14 1M5 16a8 8 0 0 0 14-1" stroke="#333" stroke-width="1.8" stroke-linecap="round"/>' +
			'<path d="M5 4v5h5M19 20v-5h-5" stroke="#333" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' +
			'</svg>';
		swapButton.onclick = () => this.swapLanguages();
		languageRow.appendChild(this.sourceLanguageButton);
		languageRow.appendChild(swapButton);
		languageRow.appendChild(this.targetLanguageButton);
		this.layout.inputSlot.appendChild(languageRow);

		this.sourceText = MobileAiTaskDialogLayout.multilineInput(
			'请输入或编辑原文',
			'原文',
			6,
		);
		this.layout.inputSlot.appendChild(
			MobileAiTaskDialogLayout.cardField('', this.sourceText),
		);
		this.resultPlaceholder = document.createElement('div');
		this.resultPlaceholder.className = 'mobile-ai-task-dialog__result-placeholder';
		this.resultPlaceholder.textContent = '翻译结果';
		this.layout.inputSlot.appendChild(this.resultPlaceholder);

		this.layout.generateButton.onclick = () => this.request();
		this.layout.stopButton.onclick = () => this.controller.cancel();
		this.layout.copyRow.onclick = () => this.controller.copy();
		this.layout.regenerateButton.onclick = () => this.request();
		this.layout.applyButton.onclick = async () => {
			const html = MobileAiResultRenderer.toHtml(this.controller.getState().preview);
			if ((window as any).ThisIsTheiOSApp) {
				if (await this.controller.acceptAsync(html) && !this.disposed) this.close();
			} else {
				this.controller.accept(html);
			}
		};

		this.sheet.setBody(this.layout.root);
		this.unsubscribe = this.controller.subscribe(() => this.render());
	}

	open(): void {
		this.controller.resetPreview();
		this.sourceText.value = MobileAiBridge.getInstance().getSelectedText();
		this.targetLanguageValue = WriterAiCatalog.DEFAULT_TARGET_LANGUAGE;
		this.sourceLanguageValue = WriterAiCatalog.DEFAULT_SOURCE_LANGUAGE;
		this.updateLanguageLabels();
		this.sheet.open();
		this.render();
		void this.refreshSelection();
	}

	private async refreshSelection(): Promise<void> {
		const initialText = this.sourceText.value;
		const text = await MobileAiBridge.getInstance().getSelectedTextAsync();
		if (!this.disposed && this.sourceText.value === initialText) {
			this.sourceText.value = text;
		}
	}

	close(): void {
		this.sheet.close();
		this.dispose();
	}

	private dispose(): void {
		if (this.disposed) return;
		this.disposed = true;
		if (this.controller.getState().state !== 'accepted') this.controller.cancel();
		this.unsubscribe();
	}

	private request(): void {
		this.controller.request(
			'translate',
			{
				sourceLang: this.sourceLanguageValue,
				targetLang: this.targetLanguageValue,
			},
			this.sourceText.value,
		);
	}

	private swapLanguages(): void {
		if (this.sourceLanguageValue === WriterAiCatalog.DEFAULT_SOURCE_LANGUAGE) {
			return;
		}
		const source = this.sourceLanguageValue;
		this.sourceLanguageValue = this.targetLanguageValue;
		this.targetLanguageValue = source;
		this.updateLanguageLabels();
	}

	private createLanguageButton(label: string, isTarget: boolean): HTMLButtonElement {
		const button = document.createElement('button');
		button.type = 'button';
		button.className =
			'mobile-ai-task-dialog__lang-select' +
			(isTarget ? ' mobile-ai-task-dialog__lang-select--target' : '');
		button.setAttribute('aria-label', label);
		button.setAttribute('aria-haspopup', 'listbox');
		button.setAttribute('aria-expanded', 'false');
		button.setAttribute('data-ios-language-picker', '');
		const value = document.createElement('span');
		value.className = 'mobile-ai-task-dialog__lang-value';
		const chevron = document.createElement('span');
		chevron.className = 'mobile-ai-task-dialog__lang-chevron';
		chevron.setAttribute('aria-hidden', 'true');
		button.appendChild(value);
		button.appendChild(chevron);
		button.onclick = () => {
			const languages = WriterAiCatalog.TRANSLATE_LANGUAGES.filter(
				(language) => !(isTarget && language === 'auto'),
			);
			const current = isTarget
				? this.targetLanguageValue
				: this.sourceLanguageValue;
			MobileAiWaiDropdown.toggle({
				anchor: button,
				labels: languages.map(
					(language) => MobileAiTranslateDialog.LANGUAGE_LABELS[language] || language,
				),
				selectedIndex: Math.max(0, languages.indexOf(current)),
				onPick: (index) => {
					const picked = languages[index];
					if (isTarget) {
						this.targetLanguageValue = picked;
					} else {
						this.sourceLanguageValue = picked;
					}
					this.updateLanguageLabels();
				},
			});
		};
		return button;
	}

	private updateLanguageLabels(): void {
		const source = this.sourceLanguageButton.querySelector(
			'.mobile-ai-task-dialog__lang-value',
		);
		const target = this.targetLanguageButton.querySelector(
			'.mobile-ai-task-dialog__lang-value',
		);
		if (source) {
			source.textContent =
				MobileAiTranslateDialog.LANGUAGE_LABELS[this.sourceLanguageValue] ||
				this.sourceLanguageValue;
		}
		if (target) {
			target.textContent =
				MobileAiTranslateDialog.LANGUAGE_LABELS[this.targetLanguageValue] ||
				this.targetLanguageValue;
		}
	}

	private render(): void {
		const state = this.controller.getState();
		MobileAiResultRenderer.renderInto(
			this.layout.resultPreview,
			state.preview,
		);
		const active = state.state === 'loading' || state.state === 'streaming' || state.state === 'inserting';
		const ready = state.state === 'ready' && !!state.preview;
		let stage: 'input' | 'result' | 'generating' = 'input';
		if (ready || state.state === 'inserting') {
			stage = 'result';
		} else if (active) {
			stage = 'generating';
		}
		this.layout.setStage(stage);
		this.resultPlaceholder.hidden = stage !== 'input';
		this.layout.generateButton.disabled = active;
		this.layout.stopButton.disabled = !active;
		this.layout.copyRow.disabled = !ready;
		this.layout.regenerateButton.disabled = !ready;
		this.layout.applyButton.disabled = !ready;
		this.layout.status.textContent =
			state.error ||
			state.warning ||
			(active
				? state.state === 'streaming'
					? 'AI 正在输出…'
					: 'AI 正在翻译…'
				: ready && !(window as any).ThisIsTheiOSApp
					? '翻译完成'
					: '');
	}
}
