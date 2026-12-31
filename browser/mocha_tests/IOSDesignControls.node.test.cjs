const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require('typescript');
const { JSDOM } = require('jsdom');

function setup(t, files, ios = true) {
	const { window } = new JSDOM('<body/>');
	t.after(() => window.close());
	const { document } = window;
	const sent = [];
	window.app = { map: {
		getDocType: () => 'spreadsheet',
		sendUnoCommand: command => sent.push(command),
		stateChangeHandler: { getItemValue: () => -1 },
	} };
	const ctx = vm.createContext({
		window, document, console,
		WriterEditorCatalog: { CHAR_COLOR_BLOCKS: [[0xffffff, 0xff0000]] },
		WriterEditorIcons: { get: () => '' },
		CalcTextFormatBridge: { observeSelection() {} },
		writerEditorMountSubpageDialog: (_, body) => ({
			open: () => document.body.replaceChildren(body),
			close: () => body.remove(),
		}),
	});
	// Instantiate the controls directly without starting the editor's map polling.
	for (const name of files) {
		const src = fs.readFileSync(__dirname + '/../src/app/' + name + '.ts', 'utf8');
		const js = ts.transpileModule(src, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
		vm.runInContext(js + ';globalThis.' + name + '=' + name, ctx);
	}
	window.ThisIsTheiOSApp = ios;
	return { ctx, document, sent };
}

test('both Calc background pickers clear with -1, distinguish white and leave other palettes alone', t => {
	const { ctx, document, sent } = setup(t, ['CalcEditorFormat', 'WriterColorPickerDialog',
		'CalcEditorPanel', 'MobileToolbarColorPicker']);
	const panel = Object.assign(Object.create(ctx.CalcEditorPanel.prototype), {
		backgroundColorRgb: -1, subHost: () => null, presentSub: d => d.open(), requestReadback() {},
	});
	const toolbar = new ctx.MobileToolbarColorPicker();
	const clear = () => document.querySelector('[aria-label="无颜色"]');
	for (const open of [() => panel.openBackgroundColorDialog(), () => toolbar.open('background')]) {
		open();
		assert.equal(clear().getAttribute('aria-pressed'), 'true');
		document.querySelector('[aria-label="颜色 #FFFFFF"]').click();
		assert.equal(clear().getAttribute('aria-pressed'), 'false');
		clear().click();
		assert.equal(clear().getAttribute('aria-pressed'), 'true');
		assert.deepEqual(sent.splice(0), [16777215, -1].map(value =>
			'.uno:BackgroundColor {"BackgroundColor.Color":{"type":"long","value":' + value + '}}'));
	}
	for (const kind of ['font', 'border']) {
		toolbar.open(kind);
		assert.equal(clear(), null);
	}
	ctx.window.app.map.getDocType = () => 'presentation';
	toolbar.open('background');
	assert.equal(clear(), null);
});

test('review switches retain command state and watermark settings stay separate', t => {
	const { ctx } = setup(t, ['WriterEditorPanel']);
	const events = [];
	const panel = Object.assign(Object.create(ctx.WriterEditorPanel.prototype), {
		reviewToggleInputs: {}, watermarkEnabled: false,
		controller: { isCommandChecked: (_, fallback) => fallback, runToggle: (f, on) => events.push([f.unocmd, on]) },
		openWatermarkDialog: () => events.push('settings'),
	});
	for (const [unocmd, defaultOn] of [['.uno:TrackChanges', false], ['.uno:ShowTrackedChanges', true]]) {
		const row = panel.createToggleRow({ unocmd, defaultOn, label: unocmd });
		ctx.document.body.appendChild(row);
		const input = row.querySelector('[role=switch]');
		assert.equal(input.checked, defaultOn);
		input.click();
		assert.deepEqual(events.pop(), [unocmd, !defaultOn]);
	}
	const row = panel.createWatermarkRow({ label: '水印' });
	row.querySelector('button').click();
	assert.equal(events.pop(), 'settings');
	assert.equal(row.querySelector('[role=switch]').checked, false);
});

test('grid switch and number format checks expose their actual state', t => {
	const { ctx, sent } = setup(t, ['CalcEditorPanel']);
	const panel = Object.assign(Object.create(ctx.CalcEditorPanel.prototype), {
		calcToggleState: { 'grid-lines': true, 'negative-red': false, 'thousands-sep': true },
		sendUno: cmd => sent.push(cmd),
	});
	const grid = panel.createGridLinesSwitchRow({ label: '显示网格线', unocmd: '.uno:ToggleSheetGrid' });
	assert.equal(grid.getAttribute('aria-checked'), 'true');
	grid.click();
	assert.equal(grid.getAttribute('aria-checked'), 'false');
	assert.deepEqual(sent, ['.uno:ToggleSheetGrid']);
	for (const id of ['negative-red', 'thousands-sep', 'vertical-stack']) {
		const card = panel.createCalcToggleCard({ id, label: id });
		assert.equal(card.getAttribute('aria-pressed'), String(panel.calcToggleState[id] ?? 'mixed'));
	}
});

test('iOS polish dropdown fits the anchor, opens upward when needed and dismisses after selection', t => {
	const { ctx, document } = setup(t, ['MobileAiWaiDropdown']);
	const anchor = document.createElement('button');
	anchor.dataset.iosAiPicker = '';
	anchor.getBoundingClientRect = () => ({ top: 600, bottom: 650, left: 30, width: 310 });
	let picked;
	ctx.MobileAiWaiDropdown.show({ anchor, labels: ['快速润色', '更正式'], onPick: index => picked = index });
	const menu = document.querySelector('[role=listbox]');
	assert.equal(menu.style.width, '310px');
	assert.equal(menu.style.transform, 'translateY(-100%)');
	menu.querySelectorAll('button')[1].click();
	assert.equal(picked, 1);
	assert.equal(menu.isConnected, false);
});

test('formula stop and result controls are mutually exclusive', t => {
	const { ctx } = setup(t, ['MobileAiTaskDialogLayout']);
	const ui = ctx.MobileAiTaskDialogLayout.create();
	for (const stage of ['input', 'generating', 'result', 'input']) {
		ui.setStage(stage);
		assert.equal(ui.stopButton.hidden, stage !== 'generating');
		assert.equal(ui.copyRow.hidden, stage !== 'result');
		assert.equal(ui.applyButton.parentElement.hidden, stage !== 'result');
	}
});

test('Android gets neither iOS editor scope nor iOS menu sizing', t => {
	const { ctx, document } = setup(t, ['MobileDocTheme', 'MobileAiWaiDropdown'], false);
	ctx.MobileDocTheme.apply('spreadsheet');
	assert.equal(document.documentElement.hasAttribute('data-ios-editor'), false);
	const anchor = document.createElement('button');
	ctx.MobileAiWaiDropdown.show({ anchor, labels: ['a'], onPick() {} });
	assert.equal(document.querySelector('[role=listbox]').style.width, '420px');
	ctx.window.ThisIsTheiOSApp = true;
	ctx.MobileDocTheme.apply('spreadsheet');
	assert.equal(document.documentElement.hasAttribute('data-ios-editor'), true);
});

test('iOS article controls show the exported sparkle and both menus expose expansion state', t => {
	const { ctx } = setup(t, ['MobileAiTaskDialogLayout', 'MobileAiWaiDropdown', 'MobileAiArticleGenerateDialog']);
	ctx.MobileAiSheet = class { setBody() {} };
	ctx.WriterAiController = { getInstance: () => ({ subscribe: () => () => {} }) };
	ctx.WriterAiArticleRegistry = { getCategories: () => ['申请类'], getByCategory: () => [{ subTypeLabel: '请假申请' }] };
	const dialog = new ctx.MobileAiArticleGenerateDialog();
	assert.equal(dialog.formGenerateBtn.querySelector('img').getAttribute('src'), 'images/ios-ai-generate.svg');
	dialog.category = '申请类';
	for (const card of [dialog.categoryCard, dialog.subTypeCard]) {
		card.click();
		assert.equal(card.getAttribute('aria-expanded'), 'true');
		ctx.MobileAiWaiDropdown.dismiss();
		assert.equal(card.getAttribute('aria-expanded'), 'false');
	}
});

test('iOS assistant restores the full send asset after stopping and Android retains the inline icon', t => {
	const { ctx, document } = setup(t, ['MobileAiAssistantPanel']);
	const panel = Object.create(ctx.MobileAiAssistantPanel.prototype);
	panel.sendButton = document.createElement('button');
	for (const busy of [false, true, false]) {
		panel.updateSendIcon(busy);
		if (busy) assert.ok(panel.sendButton.querySelector('svg rect'));
		else assert.equal(panel.sendButton.querySelector('img').getAttribute('src'), 'images/ios-ai-send.svg');
	}
	ctx.window.ThisIsTheiOSApp = false;
	panel.updateSendIcon(false);
	assert.ok(panel.sendButton.querySelector('svg path'));
});

test('iOS grid switch ignores previous UNO state until the requested value arrives', t => {
	const { ctx, sent } = setup(t, ['CalcEditorFormat', 'CalcEditorPanel']);
	let gridState = true;
	ctx.window.app.map.stateChangeHandler.getItemValue = command =>
		command === '.uno:ToggleSheetGrid' ? gridState : undefined;
	const panel = Object.assign(Object.create(ctx.CalcEditorPanel.prototype), {
		colorOverrides: {}, numberFormatPending: true, calcToggleState: {}, gridPendingUntil: 0,
		sendUno: cmd => sent.push(cmd),
	});
	panel.syncToggleStateFromDocument();
	panel.createGridLinesSwitchRow({ label: '显示网格线', unocmd: '.uno:ToggleSheetGrid' }).click();
	panel.syncToggleStateFromDocument();
	assert.equal(panel.calcToggleState['grid-lines'], false);
	gridState = false;
	panel.syncToggleStateFromDocument();
	assert.equal(panel.gridPendingUntil, 0);
	gridState = true;
	panel.syncToggleStateFromDocument();
	assert.equal(panel.calcToggleState['grid-lines'], true);
	assert.deepEqual(sent, ['.uno:ToggleSheetGrid']);
});

test('image ratio list opens above its button and reports the selected ratio', t => {
	const { ctx, document } = setup(t, ['MobileAiWaiDropdown']);
	const anchor = document.createElement('button');
	anchor.dataset.iosRatio = '';
	anchor.getBoundingClientRect = () => ({ top: 400, bottom: 430, left: 32, width: 120 });
	let picked;
	ctx.MobileAiWaiDropdown.show({
		anchor, labels: ['9:16', '1:1', '16:9'], selectedIndex: 1,
		onPick: (_, value) => { picked = value; },
	});
	const list = document.querySelector('[role=listbox]');
	assert.equal(list.style.transform, 'translateY(-100%)');
	assert.equal(list.querySelector('[aria-selected=true]').textContent, '1:1');
	list.lastElementChild.click();
	assert.equal(picked, '16:9');
	assert.equal(anchor.getAttribute('aria-expanded'), 'false');
	assert.equal(list.isConnected, false);
});

test('iOS comment list actions recheck text, edit permission and resolved state', t => {
	const { ctx } = setup(t, ['MobileWriterComments']);
	const data = { id: '7', author: 'Alice', text: 'Test' };
	const comment = { sectionProperties: { data } };
	const actions = [];
	const section = {
		getComment: id => id === data.id ? comment : null,
		modify: c => actions.push(['edit', c.sectionProperties.data.id]),
		remove: id => actions.push(['delete', id]),
	};
	let editable = true;
	ctx.app = {
		map: { getViewName: () => 'Alice', isEditMode: () => editable },
		isCommentEditingAllowed: () => true, CSections: { CommentList: { name: 'list' } },
		sectionContainer: { getSectionWithName: () => section },
	};
	const act = ctx.MobileWriterComments.performListAction;
	assert.equal(act('7', 'Test', false), true);
	assert.equal(act('7', 'stale', true), false);
	data.author = 'Bob';
	assert.equal(act('7', 'Test', false), true);
	data.author = 'Alice';
	data.resolved = true;
	assert.equal(act('7', 'Test', true), false);
	data.resolved = false;
	editable = false;
	assert.equal(act('7', 'Test', true), false);
	editable = true;
	assert.equal(act('7', 'Test', true), true);
	assert.deepEqual(actions, [['edit', '7'], ['edit', '7'], ['delete', '7']]);
});

test('iOS translation keeps language picks on swap and hides the completion line', t => {
	const { ctx, document } = setup(t, ['MobileAiTaskDialogLayout', 'MobileAiWaiDropdown', 'MobileAiTranslateDialog']);
	ctx.MobileAiSheet = class { setBody(body) { document.body.appendChild(body); } open() {} };
	ctx.WriterAiCatalog = { DEFAULT_SOURCE_LANGUAGE: 'auto', DEFAULT_TARGET_LANGUAGE: 'zh', TRANSLATE_LANGUAGES: ['auto', 'zh', 'en'] };
	const state = { state: 'idle', preview: '' };
	ctx.WriterAiController = { getInstance: () => ({ subscribe() {}, resetPreview() {}, getState: () => state }) };
	ctx.MobileAiBridge = { getInstance: () => ({ getSelectedText: () => 'hello', getSelectedTextAsync: async () => 'hello' }) };
	ctx.MobileAiResultRenderer = { renderInto() {} };
	const dialog = new ctx.MobileAiTranslateDialog();
	dialog.open();
	const source = document.querySelector('[aria-label="源语言"]');
	const target = document.querySelector('[aria-label="目标语言"]');
	assert.equal(source.textContent, '自动识别');
	source.click();
	document.querySelector('[role=listbox]').lastElementChild.click();
	document.querySelector('[aria-label="交换"]').click();
	assert.equal(source.textContent, '中文');
	assert.equal(target.textContent, 'English');
	state.state = 'ready';
	state.preview = '你好';
	dialog.render();
	assert.equal(dialog.layout.status.textContent, '');
	assert.equal(dialog.resultPlaceholder.hidden, true);
});

test('iOS Word review displays three switches without a divider between spelling and tracking', t => {
	const { ctx, document, sent } = setup(t, ['WriterEditorCatalog', 'WriterEditorController', 'WriterEditorPanel']);
	ctx.window.app.map.getDocType = () => 'text';
	const controller = Object.assign(Object.create(ctx.WriterEditorController.prototype), {
		adapter: ctx.window.app.map, getCommandValues: () => undefined, isWriterDocument: () => true,
	});
	const panel = Object.assign(Object.create(ctx.WriterEditorPanel.prototype), {
		content: document.body, reviewToggleInputs: {}, controller, isFeatureGated: () => false,
	});
	panel.renderReviewTab();
	const switches = document.querySelectorAll('[role=switch]');
	assert.deepEqual(Array.from(switches, el => el.getAttribute('aria-label')), ['拼写检查', '追踪修订', '显示修订']);
	assert.equal(switches[0].parentElement.nextElementSibling, switches[1].parentElement);
	switches[0].click();
	assert.deepEqual(sent, ['.uno:SpellOnline']);
});

for (const type of ['spreadsheet', 'presentation']) {
	test('iOS ' + type + ' image size sends numeric LOK dimensions with and without aspect lock', t => {
		const { ctx, document, sent } = setup(t, ['WriterEditorController', 'WriterEditorImageDialog']);
		ctx.app = ctx.window.app;
		Object.assign(ctx.app.map, {
			getDocType: () => type, isEditMode: () => true, _docLayer: { _viewId: 1 }, options: { doc: 'test' },
		});
		const point = (x, y) => [{ point: { x, y } }];
		const rectangle = { 2: point(2268, 0), 4: point(0, 1134), 5: point(4536, 1134), 7: point(2268, 2268) };
		ctx.GraphicSelection = {
			extraInfo: { type: 22, id: 'pic', handles: { kinds: { rectangle } } },
			handlesSection: {}, rectangle: {}, hasActiveSelection: () => true,
		};
		ctx.cool = { SimplePoint: class {
			constructor(x, y) { this.distanceTo = ([a, b]) => Math.hypot(x - a, y - b); }
		} };
		vm.runInContext('new WriterEditorImageEditDialog(WriterEditorController.getInstance()).open()', ctx);
		const [width, height, lock] = document.querySelectorAll('input');
		const apply = document.querySelector('.writer-image-option');
		const edit = (field, value) => {
			field.value = value;
			field.dispatchEvent(new ctx.window.Event('input'));
		};
		assert.equal(apply.disabled, true);
		edit(width, '4');
		assert.equal(Number(height.value), 2);
		if (type === 'presentation') {
			lock.click();
			edit(height, '3');
		}
		apply.click();
		assert.equal(sent.length, 1);
		assert.ok(sent[0].startsWith('.uno:TransformDialog '));
		assert.deepEqual(JSON.parse(sent[0].slice('.uno:TransformDialog '.length)), {
			TransformWidth: { type: 'long', value: 2268 },
			TransformHeight: { type: 'long', value: type === 'presentation' ? 1701 : 1134 },
		});
	});
}
