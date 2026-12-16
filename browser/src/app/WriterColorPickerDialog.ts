/*
 * Function-panel color picker (Calc / Impress font & fill).
 *
 * Matches Android CalcFontColorPickerController: inline subpage, F2F3F5 cards,
 * 6-column rows with 20px row gap, check overlay on selection; pick does not close.
 */

interface WriterColorPickerEntry {
	index: number;
	rgb: number;
}

class WriterColorPickerDialog {
	private readonly subpage: { open(): void; close(): void };
	private selectedIndex: number | null;
	private readonly checkNodes: HTMLSpanElement[] = [];
	private pickSequence = 0;

	constructor(
		title: string,
		initialRgb: number | null,
		onPick: (rgb: number) => void | boolean | Promise<boolean | null>,
		host?: WriterEditorInlineSubpageHost | null,
		blocks?: WriterColorPickerEntry[][],
		confirmPick = false,
	) {
		const catalog =
			blocks ||
			WriterColorPickerDialog.blocksFromCalcPalette();
		this.selectedIndex = WriterColorPickerDialog.indexForRgb(
			catalog,
			initialRgb,
		);
		const body = this.buildBody(catalog, (entry) => {
			const previousIndex = this.selectedIndex;
			const sequence = ++this.pickSequence;
			if (!confirmPick) {
				this.selectedIndex = entry.index;
				this.refreshChecks(catalog);
			}
			let result: void | boolean | Promise<boolean | null>;
			try {
				result = onPick(entry.rgb);
			} catch (_) {
				if (!confirmPick) throw _;
				result = false;
			}
			if (confirmPick) {
				Promise.resolve<void | boolean | null>(result).then((applied) => {
					if (sequence !== this.pickSequence) return;
					this.selectedIndex = applied === true ? entry.index : previousIndex;
					this.refreshChecks(catalog);
				}).catch(() => {
					if (sequence !== this.pickSequence) return;
					this.selectedIndex = previousIndex;
					this.refreshChecks(catalog);
				});
			}
		});
		this.subpage = writerEditorMountSubpageDialog(title, body, host);
	}

	open(): void {
		this.subpage.open();
	}

	close(): void {
		this.subpage.close();
	}

	private buildBody(
		blocks: WriterColorPickerEntry[][],
		onClick: (entry: WriterColorPickerEntry) => void,
	): HTMLElement {
		const root = document.createElement('div');
		root.className = 'writer-function-color-picker';

		blocks.forEach((block, blockIndex) => {
			if (blockIndex > 0) {
				const gap = document.createElement('div');
				gap.className = 'writer-function-color-picker__block-gap';
				gap.setAttribute('aria-hidden', 'true');
				root.appendChild(gap);
			}
			const card = document.createElement('div');
			card.className = 'writer-function-color-picker__card';
			const cols = 6;
			for (let i = 0; i < block.length; i += cols) {
				const row = document.createElement('div');
				row.className = 'writer-function-color-picker__row';
				if (i > 0) {
					row.classList.add('writer-function-color-picker__row--spaced');
				}
				for (let j = i; j < Math.min(i + cols, block.length); j++) {
					row.appendChild(
						this.swatchCell(block[j], onClick),
					);
				}
				card.appendChild(row);
			}
			root.appendChild(card);
		});
		return root;
	}

	private swatchCell(
		entry: WriterColorPickerEntry,
		onClick: (entry: WriterColorPickerEntry) => void,
	): HTMLButtonElement {
		const button = document.createElement('button');
		button.type = 'button';
		button.className = 'writer-function-color-picker__cell';
		button.setAttribute(
			'aria-label',
			entry.rgb === -1 ? '无颜色' : '颜色 #' + WriterColorPickerDialog.hex(entry.rgb),
		);

		const swatch = document.createElement('span');
		swatch.className = 'writer-function-color-picker__swatch';
		button.appendChild(swatch);
		if (entry.rgb === -1) {
			button.classList.add('writer-function-color-picker__cell--none');
			button.appendChild(document.createTextNode('无颜色'));
		} else {
			swatch.style.backgroundColor = '#' + WriterColorPickerDialog.hex(entry.rgb);
		}

		const check = document.createElement('span');
		check.className = 'writer-function-color-picker__check';
		check.setAttribute('aria-hidden', 'true');
		const light = WriterColorPickerDialog.isLightSwatch(entry.rgb);
		check.style.color = light ? '#333333' : '#ffffff';
		check.innerHTML =
			'<svg viewBox="0 0 24 24" width="20" height="20"><path fill="currentColor" d="M9 16.2 4.8 12l-1.4 1.4L9 19 21 7l-1.4-1.4z"/></svg>';
		const selected =
			this.selectedIndex !== null && this.selectedIndex === entry.index;
		check.hidden = !selected;
		button.setAttribute('aria-pressed', String(selected));
		this.checkNodes.push(check);
		button.appendChild(check);

		button.onclick = () => onClick(entry);
		return button;
	}

	private refreshChecks(blocks: WriterColorPickerEntry[][]): void {
		let nodeIndex = 0;
		blocks.forEach((block) => {
			block.forEach((entry) => {
				const check = this.checkNodes[nodeIndex];
				if (check) {
					const selected =
						this.selectedIndex !== null &&
						this.selectedIndex === entry.index;
					check.hidden = !selected;
					check.parentElement?.setAttribute('aria-pressed', String(selected));
				}
				nodeIndex++;
			});
		});
	}

	static cellFillBlocks(): WriterColorPickerEntry[][] {
		// Calc's transparent background is distinct from an explicit white RGB fill.
		return [[{ index: 0, rgb: -1 }], ...WriterColorPickerDialog.blocksFromCalcPalette()];
	}

	private static blocksFromCalcPalette(): WriterColorPickerEntry[][] {
		let index = 1;
		return WriterEditorCatalog.CHAR_COLOR_BLOCKS.map((block) =>
			block.map((rgb) => ({ index: index++, rgb })),
		);
	}

	private static indexForRgb(
		blocks: WriterColorPickerEntry[][],
		rgb: number | null,
	): number | null {
		if (rgb === null) {
			return null;
		}
		for (const block of blocks) {
			for (const entry of block) {
				if (entry.rgb === rgb) {
					return entry.index;
				}
			}
		}
		return null;
	}

	private static hex(rgb: number): string {
		let text = (rgb & 0xffffff).toString(16).toUpperCase();
		while (text.length < 6) {
			text = '0' + text;
		}
		return text;
	}

	private static isLightSwatch(rgb: number): boolean {
		const r = (rgb >> 16) & 0xff;
		const g = (rgb >> 8) & 0xff;
		const b = rgb & 0xff;
		return 0.299 * r + 0.587 * g + 0.114 * b > 186;
	}
}

class ImpressSolidColorPickerDialog extends WriterColorPickerDialog {
	constructor(
		title: string,
		initialRgb: number | null,
		onPick: (rgb: number) => void | boolean | Promise<boolean | null>,
		host?: WriterEditorInlineSubpageHost | null,
		confirmPick = false,
	) {
		super(title, initialRgb, onPick, host, ImpressSolidColorCatalog.BLOCKS, confirmPick);
	}
}
