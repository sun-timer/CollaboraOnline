/*
 * Anchored single-choice menu (Android WaiDropdownPopup subset).
 */

interface MobileAiWaiDropdownOptions {
	anchor: HTMLElement;
	labels: string[];
	selectedIndex?: number;
	onPick: (index: number, label: string) => void;
	onDismiss?: () => void;
}

class MobileAiWaiDropdown {
	private static activeRoot: HTMLDivElement | null = null;
	private static activeAnchor: HTMLElement | null = null;
	private static activeDismiss?: () => void;

	static toggle(options: MobileAiWaiDropdownOptions): boolean {
		if (MobileAiWaiDropdown.activeAnchor === options.anchor) {
			MobileAiWaiDropdown.dismiss();
			return false;
		}
		MobileAiWaiDropdown.show(options);
		return MobileAiWaiDropdown.activeAnchor === options.anchor;
	}

	static show(options: MobileAiWaiDropdownOptions): void {
		MobileAiWaiDropdown.dismiss();
		const labels = options.labels;
		if (!labels.length) {
			return;
		}
		const selectedIndex = Math.max(
			0,
			Math.min(options.selectedIndex || 0, labels.length - 1),
		);

		const root = document.createElement('div');
		root.className = 'mobile-ai-wai-dropdown-root';
		root.setAttribute('role', 'presentation');
		root.onclick = (event) => {
			if (event.target === root) {
				MobileAiWaiDropdown.dismiss();
			}
		};

		const panel = document.createElement('div');
		panel.className = 'mobile-ai-wai-dropdown-panel';
		panel.setAttribute('role', 'listbox');
		panel.onclick = (event) => event.stopPropagation();

		const rect = options.anchor.getBoundingClientRect();
		const languagePicker = options.anchor.hasAttribute('data-ios-language-picker');
		const ratioPicker = options.anchor.hasAttribute('data-ios-ratio');
		const iosPicker = ratioPicker ||
			options.anchor.hasAttribute('data-ios-ai-picker') || languagePicker;
		const maxWidth = Math.min(window.innerWidth - 24, 420);
		const left = Math.max(
			12,
			Math.min(rect.left, window.innerWidth - maxWidth - 12),
		);
		panel.style.top = Math.round(rect.bottom + 6) + 'px';
		panel.style.left = Math.round(left) + 'px';
		panel.style.width = Math.round(Math.max(rect.width, maxWidth)) + 'px';

		if (iosPicker) {
			if (ratioPicker) {
				panel.dataset.iosRatio = '';
			} else if (languagePicker) {
				panel.dataset.iosLanguagePicker = '';
			} else {
				panel.dataset.iosAiPicker = '';
			}
			options.anchor.setAttribute('aria-expanded', 'true');
			const viewport = window.visualViewport;
			const top = viewport?.offsetTop || 0;
			const bottom = top + (viewport?.height || window.innerHeight);
			const below = bottom - rect.bottom - 8;
			const above = rect.top - top - 8;
			const upwards = ratioPicker ? above >= 160 || above > below : below < 280 && above > below;
			panel.style.width = (ratioPicker ? Math.min(192, window.innerWidth - rect.left - 8) : rect.width) + 'px';
			panel.style.left = rect.left + 'px';
			panel.style.maxHeight = Math.max(0, Math.min(280, upwards ? above : below)) + 'px';
			panel.style.top = (upwards ? rect.top : rect.bottom) + 'px';
			if (languagePicker) {
				const width = Math.max(rect.width, 180);
				panel.style.width = width + 'px';
				const left = Math.max(
					8,
					Math.min(rect.right - width, window.innerWidth - width - 8),
				);
				panel.style.left = left + 'px';
				panel.style.top = rect.bottom + 4 + 'px';
				panel.style.transform = '';
			} else if (upwards) {
				panel.style.transform = 'translateY(-100%)';
			}
		}

		labels.forEach((label, index) => {
			const row = document.createElement('button');
			row.type = 'button';
			row.className =
				'mobile-ai-wai-dropdown-row' +
				(index === selectedIndex ? ' mobile-ai-wai-dropdown-row--selected' : '');
			row.setAttribute('role', 'option');
			if (iosPicker) row.setAttribute('aria-selected', String(index === selectedIndex));
			const labelSpan = document.createElement('span');
			labelSpan.className = 'mobile-ai-wai-dropdown-row__label';
			labelSpan.textContent = label;
			row.appendChild(labelSpan);
			if (iosPicker) {
				const check = document.createElement('span');
				check.className = 'mobile-ai-wai-dropdown-row__check';
				check.setAttribute('aria-hidden', 'true');
				row.appendChild(check);
			}
			row.onclick = () => {
				options.onPick(index, label);
				MobileAiWaiDropdown.dismiss();
			};
			panel.appendChild(row);
		});

		root.appendChild(panel);
		document.body.appendChild(root);
		MobileAiWaiDropdown.activeRoot = root;
		MobileAiWaiDropdown.activeAnchor = options.anchor;
		MobileAiWaiDropdown.activeDismiss = options.onDismiss;
	}

	static dismiss(): void {
		if (!MobileAiWaiDropdown.activeRoot) {
			return;
		}
		MobileAiWaiDropdown.activeRoot.remove();
		MobileAiWaiDropdown.activeRoot = null;
		if (
			MobileAiWaiDropdown.activeAnchor?.hasAttribute('data-ios-ratio') ||
			MobileAiWaiDropdown.activeAnchor?.hasAttribute('data-ios-ai-picker') ||
			MobileAiWaiDropdown.activeAnchor?.hasAttribute('data-ios-language-picker')
		) {
			MobileAiWaiDropdown.activeAnchor.setAttribute('aria-expanded', 'false');
		}
		MobileAiWaiDropdown.activeAnchor = null;
		const onDismiss = MobileAiWaiDropdown.activeDismiss;
		MobileAiWaiDropdown.activeDismiss = undefined;
		if (onDismiss) onDismiss();
	}
}
