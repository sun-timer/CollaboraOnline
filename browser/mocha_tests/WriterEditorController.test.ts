/* -*- js-indent-level: 8 -*- */
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 */

var assert = require('assert').strict;

describe('WriterEditorController', function () {
	interface FakeWriterEditorAdapter extends WriterEditorAdapterLike {
		calls: {
			sendUnoCommand: string[];
			sendExecuteSearch: { [key: string]: any }[];
			postMobileMessage: string[];
			downloadAs: { name: string; format: string; options?: string; id?: string }[];
		};
		setToolbarCommandValues?(command: string, values: { [key: string]: any }): void;
	}

	function createFakeAdapter(docType: string): FakeWriterEditorAdapter {
		const calls: FakeWriterEditorAdapter['calls'] = {
			sendUnoCommand: [],
			sendExecuteSearch: [],
			postMobileMessage: [],
			downloadAs: [],
		};
		const commandValues: { [command: string]: { [key: string]: any } | undefined } = {};
		return {
			calls,
			sendUnoCommand(command: string): void {
				calls.sendUnoCommand.push(command);
			},
			getToolbarCommandValues(command: string): { [key: string]: any } | undefined {
				return commandValues[command];
			},
			setToolbarCommandValues(command: string, values: { [key: string]: any }): void {
				commandValues[command] = values;
			},
			getDocType(): string {
				return docType;
			},
			getSelectedText(): string {
				return '';
			},
			sendExecuteSearch(searchCmd: { [key: string]: any }): void {
				calls.sendExecuteSearch.push(searchCmd);
			},
			postMobileMessage(message: string): void {
				calls.postMobileMessage.push(message);
			},
			downloadAs(name: string, format: string, options?: string, id?: string): void {
				calls.downloadAs.push({ name, format, options, id });
			},
		};
	}

	it('dispatches a plain command via the adapter', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const alignLeft = WriterEditorCatalog.getFeature('align-left');
		assert.ok(alignLeft);

		const result = controller.run(alignLeft);

		assert.deepEqual(result, { dispatched: 'unocmd', command: '.uno:LeftPara' });
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:LeftPara']);
	});

	it('does not dispatch on a non-Writer document', function () {
		const adapter = createFakeAdapter('spreadsheet');
		const controller = new WriterEditorController(adapter);
		const alignLeft = WriterEditorCatalog.getFeature('align-left');
		assert.ok(alignLeft);

		const result = controller.run(alignLeft);

		assert.deepEqual(result, { dispatched: 'none', reason: 'not_writer_document' });
		assert.deepEqual(adapter.calls.sendUnoCommand, []);
	});

	it('dispatches all ten Impress character and paragraph quick actions', function () {
		const adapter = createFakeAdapter('presentation');
		const controller = new WriterEditorController(adapter);
		const commands = ['.uno:Bold', '.uno:Italic', '.uno:Underline', '.uno:Strikeout',
			'.uno:LeftPara', '.uno:CenterPara', '.uno:RightPara', '.uno:JustifyPara',
			'.uno:DefaultBullet', '.uno:DefaultNumbering'];
		commands.forEach((command, index) => {
			const result = controller.run({ id: index < 4 ? 'char-quick' : 'para-quick',
				label: '', tab: 'default', icon: '', kind: 'command', unocmd: command });
			assert.deepEqual(result, { dispatched: 'unocmd', command });
		});
		assert.deepEqual(adapter.calls.sendUnoCommand, commands);
	});

	it('keeps unrelated presentation commands and spreadsheet quick actions blocked', function () {
		['presentation', 'spreadsheet', 'drawing'].forEach((docType) => {
			const adapter = createFakeAdapter(docType);
			const controller = new WriterEditorController(adapter);
			const feature: WriterEditorFeature = { id: 'char-quick', label: '', tab: 'default',
				icon: '', kind: 'command', unocmd: '.uno:Bold' };
			if (docType !== 'presentation') {
				assert.deepEqual(controller.run(feature), { dispatched: 'none', reason: 'not_writer_document' });
			}
			assert.deepEqual(controller.run({ ...feature, unocmd: '.uno:InsertPageHeader' }),
				{ dispatched: 'none', reason: 'not_writer_document' });
			assert.deepEqual(controller.run({ ...feature, id: 'writer-only' }),
				{ dispatched: 'none', reason: 'not_writer_document' });
			assert.deepEqual(adapter.calls.sendUnoCommand, []);
		});
	});

	it('exports a PDF via downloadAs', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const exportPdf = WriterEditorCatalog.getFeature('export-pdf');
		assert.ok(exportPdf);

		const result = controller.run(exportPdf);

		assert.deepEqual(result, { dispatched: 'export', kind: 'pdf' });
		assert.equal(adapter.calls.downloadAs.length, 1);
		assert.equal(adapter.calls.downloadAs[0].name, 'document.pdf');
		assert.equal(adapter.calls.downloadAs[0].format, 'pdf');
	});

	it('prints through the print download id', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const print = WriterEditorCatalog.getFeature('print');
		assert.ok(print);

		const result = controller.run(print);

		assert.deepEqual(result, { dispatched: 'export', kind: 'print' });
		assert.equal(adapter.calls.downloadAs.length, 1);
		assert.equal(adapter.calls.downloadAs[0].id, 'print');
	});

	it('reports a dialog for dialog-kind features without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const fontName = WriterEditorCatalog.getFeature('font-name');
		assert.ok(fontName);

		const result = controller.run(fontName);

		assert.deepEqual(result, { dispatched: 'dialog', dialog: 'fontName' });
		assert.deepEqual(adapter.calls.sendUnoCommand, []);
	});

	it('dispatches .uno:Save for the save feature', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const save = WriterEditorCatalog.getFeature('save');
		assert.ok(save);

		const result = controller.run(save);

		assert.deepEqual(result, { dispatched: 'save' });
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:Save']);
	});

	it('returns missing_feature for a null feature', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		assert.deepEqual(controller.run(null), {
			dispatched: 'none',
			reason: 'missing_feature',
		});
	});

	it('builds a valid search payload for a replace', function () {
		const searchCmd = WriterEditorController.buildSearchCmd(
			'abc',
			'def',
			false,
		WriterEditorSearch.CMD_REPLACE,
		);
		assert.equal(searchCmd['SearchItem.SearchString'].value, 'abc');
		assert.equal(searchCmd['SearchItem.ReplaceString'].value, 'def');
		assert.equal(searchCmd['SearchItem.Command'].value, WriterEditorSearch.CMD_REPLACE);
		assert.equal(searchCmd['SearchItem.SearchFlags'].value, 0);
		assert.equal(searchCmd['SearchItem.TransliterateFlags'].value, 0x100);
		assert.equal(searchCmd['SearchItem.Backward'].value, false);
	});

	it('observes case-sensitive and whole-word flags', function () {
		const searchCmd = WriterEditorController.buildSearchCmd(
			'abc',
			'',
			false,
			WriterEditorSearch.CMD_REPLACE_ALL,
			{ caseSensitive: true, wholeWord: true },
		);
		assert.equal(
			searchCmd['SearchItem.SearchFlags'].value,
			WriterEditorSearch.FLAG_WHOLE_WORD,
		);
		assert.equal(searchCmd['SearchItem.TransliterateFlags'].value, 0);
		assert.equal(searchCmd['SearchItem.Command'].value, WriterEditorSearch.CMD_REPLACE_ALL);
		assert.equal(searchCmd['SearchItem.TransliterateFlags'].value, 0);
	});

	it('keeps case matching independent of whole-word matching in all four combinations', function () {
		[false, true].forEach((caseSensitive) => [false, true].forEach((wholeWord) => {
			const payload = WriterEditorController.buildSearchCmd('Aa', '', false, 0,
				{ caseSensitive, wholeWord });
			assert.equal(payload['SearchItem.SearchFlags'].value, wholeWord ? 16 : 0);
			assert.equal(payload['SearchItem.TransliterateFlags'].value, caseSensitive ? 0 : 0x100);
		}));
	});

	it('executes a find and replace over the adapter', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFindReplace('abc', 'def', false);

		assert.equal(result.executed, true);
		assert.equal(adapter.calls.sendExecuteSearch.length, 1);
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.SearchString'].value, 'abc');
	});

	it('records native undo on iOS after replace dispatch', function () {
		(window as any).ThisIsTheiOSApp = true;
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		controller.runFindReplace('abc', 'def', true);

		assert.deepEqual(adapter.calls.postMobileMessage, [
			'NATIVE_UNDO_RECORD reason=find_replace_all',
		]);
		delete (window as any).ThisIsTheiOSApp;
	});

	it('rejects an empty query without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFindReplace('', 'def', false);

		assert.equal(result.executed, false);
		assert.equal(result.reason, 'empty_query');
		assert.equal(adapter.calls.sendExecuteSearch.length, 0);
	});

	it('rejects find/replace on a non-Writer document', function () {
		const adapter = createFakeAdapter('presentation');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFindReplace('abc', 'def', false);

		assert.equal(result.executed, false);
		assert.equal(result.reason, 'not_writer_document');
		assert.equal(adapter.calls.sendExecuteSearch.length, 0);
	});
	it('applies a font name via the CharFontName command', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyFontName('Arial');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:CharFontName {"CharFontName.FamilyName":{"type":"string","value":"Arial"}}');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('applies a font size via the FontHeight command', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyFontSize('12');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:FontHeight {"FontHeight.Height":{"type":"float","value":"12"}}');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('rejects an empty font name without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyFontName('');

		assert.deepEqual(result, { dispatched: 'none', reason: 'empty_font' });
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});
	it('inserts a table via the InsertTable command', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertTable(3, 4);

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:InsertTable {"Columns":{"type":"long","value":3},"Rows":{"type":"long","value":4}}');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('applies page margins via PageLRMargin and PageULMargin', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyMargins(2540, 2540, 2540, 2540);

		assert.equal(result.dispatched, 'unocmd');
		assert.deepEqual(adapter.calls.sendUnoCommand, [
			'.uno:PageLRMargin?Page.Left:long=2540&Page.Right:long=2540',
			'.uno:PageULMargin?Page.Upper:long=2540&Page.Lower:long=2540',
		]);
	});

	it('rejects an invalid table size without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertTable(0, 3);

		assert.deepEqual(result, { dispatched: 'none', reason: 'invalid_table' });
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});
	it('inserts a basic shape via the BasicShapes command', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertShape('rectangle');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:BasicShapes.rectangle');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('rejects an empty shape name without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertShape('');

		assert.deepEqual(result, { dispatched: 'none', reason: 'empty_shape' });
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});

	it('inserts a catalog shape via insertShapeUno', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertShapeUno('.uno:Line');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:Line');
		assert.equal(adapter.calls.sendUnoCommand[0], '.uno:Line');
	});

	it('inserts ArrowShapes via insertShapeUno', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertShapeUno('.uno:ArrowShapes.right-arrow');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:ArrowShapes.right-arrow');
	});
	it('applies a paragraph style via StyleApply', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyStyle('Heading 1');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:StyleApply {"Style":{"type":"string","value":"Heading 1"},"FamilyName":{"type":"string","value":"ParagraphStyles"}}');
	});

	it('applies a watermark with clamped angle and transparency', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyWatermark('内部', 400, 120);

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:Watermark {"Text":{"type":"string","value":"内部"},"Font":{"type":"string","value":"Noto Serif CJK SC"},"Angle":{"type":"long","value":360},"Transparency":{"type":"long","value":100},"Color":{"type":"long","value":12632256}}');
	});

	it('applies a paper format via AttributePageSize', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyPaperFormat('4');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:AttributePageSize?PaperFormat:short=4');
	});

	it('inserts an image over the mobile insertfile channel', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertImage('pic.png', 'AAAA');

		assert.deepEqual(result, {
			dispatched: 'message',
			message: 'insertfile name=pic.png type=graphic data=AAAA',
		});
		assert.deepEqual(adapter.calls.postMobileMessage, ['insertfile name=pic.png type=graphic data=AAAA']);
	});

	it('requests native image picker over WRITER_OPEN_IMAGE_PICKER', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.requestNativeImagePicker();

		assert.deepEqual(result, {
			dispatched: 'message',
			message: 'WRITER_OPEN_IMAGE_PICKER',
		});
		assert.deepEqual(adapter.calls.postMobileMessage, ['WRITER_OPEN_IMAGE_PICKER']);
	});

	it('inserts a comment via InsertAnnotation Author/Text', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertComment('你好', 'Alice');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(
			command,
			'.uno:InsertAnnotation {"Author":{"type":"string","value":"Alice"},"Text":{"type":"string","value":"你好"}}',
		);
	});

	it('rejects an empty comment without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		assert.deepEqual(controller.insertComment('   '), {
			dispatched: 'none',
			reason: 'empty_comment',
		});
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});

	it('resolves the comment author from the Settings nickname first', function () {
		const withView = (name: string) => ({
			app: { map: { _docLayer: { _viewId: 3 }, getViewName: () => name } },
		});

		// Injected iOS Settings nickname wins over a stale core view name.
		assert.equal(
			WriterEditorCommentDialog.resolveAuthorNameFrom({
				__coolIOSUserName: '  小明  ',
				...withView('orangepi'),
			}),
			'小明',
		);
		// A saved Settings nickname wins over LocalUser#N and is never replaced by it.
		assert.equal(
			WriterEditorCommentDialog.resolveAuthorNameFrom({
				__coolIOSUserName: '小明',
				...withView('LocalUser#2'),
			}),
			'小明',
		);
		assert.notEqual(
			WriterEditorCommentDialog.resolveAuthorNameFrom({
				__coolIOSUserName: '小明',
				...withView('LocalUser#2'),
			}),
			'LocalUser#2',
		);
		// Without an injected nickname, fall back to the core view name.
		assert.equal(WriterEditorCommentDialog.resolveAuthorNameFrom(withView('Alice')), 'Alice');
		// A blank injected nickname is ignored.
		assert.equal(
			WriterEditorCommentDialog.resolveAuthorNameFrom({
				__coolIOSUserName: '   ',
				...withView('Bob'),
			}),
			'Bob',
		);
		// Injected or core LocalUser#N is a LOK placeholder, not a nickname.
		assert.equal(
			WriterEditorCommentDialog.resolveAuthorNameFrom({
				__coolIOSUserName: 'LocalUser#2',
				...withView('LocalUser#2'),
			}),
			'用户昵称',
		);
		// Nothing known: placeholder.
		assert.equal(WriterEditorCommentDialog.resolveAuthorNameFrom({}), '用户昵称');
	});

	it('saves as via a downloadas message', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.saveAs('pdf');

		assert.equal(result.dispatched, 'message');
		assert.equal(adapter.calls.postMobileMessage[0], 'downloadas name=document.pdf format=pdf id=saveas');
	});

	it('exports via a downloadas message', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.exportAs('docx');

		assert.equal(result.dispatched, 'export');
		assert.equal(adapter.calls.postMobileMessage[0], 'downloadas name=export.docx format=docx');
	});

	it('rejects an empty image or format without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		assert.deepEqual(controller.insertImage('a.png', ''), { dispatched: 'none', reason: 'empty_image' });
		assert.deepEqual(controller.saveAs(''), { dispatched: 'none', reason: 'empty_format' });
		assert.deepEqual(controller.exportAs(''), { dispatched: 'none', reason: 'empty_format' });
		assert.equal(adapter.calls.postMobileMessage.length, 0);
	});
	it('runs a forward find over the adapter with CMD_FIND', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFind('abc', false);

		assert.equal(result.executed, true);
		assert.equal(result.command, 0);
		assert.equal(adapter.calls.sendExecuteSearch.length, 1);
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.SearchString'].value, 'abc');
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.Command'].value, 0);
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.Backward'].value, false);
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.TransliterateFlags'].value, 0x100);
		assert.equal('SearchItem.SearchStartPointX' in adapter.calls.sendExecuteSearch[0], false);
	});

	it('runs a backward find with the backward flag', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFind('abc', true);

		assert.equal(result.executed, true);
		assert.equal(adapter.calls.sendExecuteSearch[0]['SearchItem.Backward'].value, true);
	});

	it('rejects an empty find query without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.runFind('', false);

		assert.equal(result.executed, false);
		assert.equal(result.reason, 'empty_query');
		assert.equal(adapter.calls.sendExecuteSearch.length, 0);
	});
	it('applies a custom paper size via AttributePageSize width/height', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyCustomPaperSize(21, 29.7);

		assert.equal(result.dispatched, 'unocmd');
		assert.deepEqual(adapter.calls.sendUnoCommand, [
			'.uno:AttributePageSize?AttributePageSize.Width:long=21000&AttributePageSize.Height:long=29700',
		]);
	});

	it('rounds custom paper cm to hundredths of mm', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		controller.applyCustomPaperSize(21.05, 5);

		assert.deepEqual(adapter.calls.sendUnoCommand, [
			'.uno:AttributePageSize?AttributePageSize.Width:long=21050&AttributePageSize.Height:long=5000',
		]);
	});

	it('rejects invalid custom paper sizes without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		assert.deepEqual(controller.applyCustomPaperSize(0, 10), { dispatched: 'none', reason: 'invalid_paper_size' });
		assert.deepEqual(controller.applyCustomPaperSize(10, -1), { dispatched: 'none', reason: 'invalid_paper_size' });
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});

	it('applies a watermark with a chosen font', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyWatermark('内部', 45, 50, 'Liberation Sans');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.ok(command.indexOf('"Font":{"type":"string","value":"Liberation Sans"}') >= 0);
	});

	it('enables change tracking via TrackChangesInAllViews', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.trackChanges(true);

		assert.equal(result.dispatched, 'unocmd');
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:TrackChangesInAllViews']);
	});

	it('disables change tracking via TrackChanges bool=false', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.trackChanges(false);

		assert.equal(result.dispatched, 'unocmd');
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:TrackChanges?TrackChanges:bool=false']);
	});

	it('reads toggle state from getToolbarCommandValues', function () {
		const adapter = createFakeAdapter('text');
		adapter.setToolbarCommandValues!('.uno:TrackChanges', { checked: 'true' });
		const controller = new WriterEditorController(adapter);

		assert.equal(controller.isCommandChecked('.uno:TrackChanges', false), true);
		assert.equal(controller.isCommandChecked('.uno:ShowTrackedChanges', true), true);
	});

	it('dispatches show tracked changes via runToggle', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const feature = WriterEditorCatalog.getFeature('show-tracked-changes');
		assert.ok(feature);

		const result = controller.runToggle(feature, true);

		assert.deepEqual(result, {
			dispatched: 'toggle',
			command: '.uno:ShowTrackedChanges',
			enabled: true,
		});
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:ShowTrackedChanges']);
	});

	it('dispatches track changes toggle via runToggle', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const feature = WriterEditorCatalog.getFeature('track-changes');
		assert.ok(feature);

		const result = controller.runToggle(feature, true);

		assert.equal(result.dispatched, 'toggle');
		assert.deepEqual(adapter.calls.sendUnoCommand, ['.uno:TrackChangesInAllViews']);
	});
	it('inserts a default chart (column) without a template override', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertChart('column');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command,
			'.uno:InsertObjectChart {"RangeList":{"type":"string","value":""},"InNewTable":{"type":"boolean","value":false}}');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('inserts a pie chart with its chart2 template', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertChart('pie');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command,
			'.uno:InsertObjectChart {"RangeList":{"type":"string","value":""},"InNewTable":{"type":"boolean","value":false},"ChartTemplate":{"type":"string","value":"com.sun.star.chart2.template.Pie"}}');
	});

	it('inserts a curved line chart with template and curve style', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.insertChart('line-curve');

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command,
			'.uno:InsertObjectChart {"RangeList":{"type":"string","value":""},"InNewTable":{"type":"boolean","value":false},"ChartTemplate":{"type":"string","value":"com.sun.star.chart2.template.LineSymbol"},"ChartCurveStyle":{"type":"int32","value":1}}');
	});

	it('rejects an unknown chart type without dispatching', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		assert.deepEqual(controller.insertChart(''), { dispatched: 'none', reason: 'unknown_chart_type' });
		assert.deepEqual(controller.insertChart('nope'), { dispatched: 'none', reason: 'unknown_chart_type' });
		assert.equal(adapter.calls.sendUnoCommand.length, 0);
	});
	it('applies a font color via FontColor.Color long arg', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyFontColor(0xE65D61);

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:FontColor {"FontColor.Color":{"type":"long","value":15097185}}');
		assert.equal(adapter.calls.sendUnoCommand[0], command);
	});

	it('applies a highlight color via CharBackColor.Color long arg', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);

		const result = controller.applyHighlightColor(0xFFFF00);

		assert.equal(result.dispatched, 'unocmd');
		const command = result.dispatched === 'unocmd' ? result.command : '';
		assert.equal(command, '.uno:CharBackColor {"CharBackColor.Color":{"type":"long","value":16776960}}');
	});

	it('sends signed twips for Android image resizing in Writer, Calc and Impress', function () {
		const g = window as any;
		const saved = [g.ThisIsTheAndroidApp, app.map, GraphicSelection];
		try {
			g.ThisIsTheAndroidApp = true;
			for (const doc of ['text', 'spreadsheet', 'presentation']) {
				const adapter = createFakeAdapter(doc);
				const controller = new WriterEditorController(adapter);
				app.map = { getDocType: () => doc, isEditMode: () => true, options: { doc }, _docLayer: { _viewId: 9 } };
				GraphicSelection = {
					extraInfo: { id: 'pic', type: 22, isWriterGraphic: doc === 'text', handles: { kinds: { rectangle: {} } } },
					handlesSection: {}, rectangle: {}, hasActiveSelection: () => true,
				};
				controller.editImage('size', 2268, 1134, 'pic', 9, doc);
				assert.equal(adapter.calls.sendUnoCommand[0], '.uno:TransformDialog {"TransformWidth":{"type":"long","value":2268},"TransformHeight":{"type":"long","value":1134}}');
				for (const width of [0, 0x80000000]) {
					assert.equal(controller.editImage('size', width, 1134, 'pic', 9, doc).dispatched, 'none');
				}
				assert.equal(adapter.calls.sendUnoCommand.length, 1);
			}
		} finally {
			[g.ThisIsTheAndroidApp, app.map, GraphicSelection] = saved;
		}
	});

	it('dispatches image sizing and 90 degree rotations through core transform args', function () {
		const adapter = createFakeAdapter('text');
		const controller = new WriterEditorController(adapter);
		const previousSelection = GraphicSelection;
		const previousMap = app.map;
		const previousIOS = (window as any).ThisIsTheiOSApp;
		(window as any).ThisIsTheiOSApp = true;
		app.map = { getDocType: () => 'text', isEditMode: () => true, options: { doc: 'doc-a' }, _docLayer: { _viewId: 9 } };
		GraphicSelection = {
			extraInfo: { id: 'image-1', isWriterGraphic: true, isResizable: true, isRotatable: true, handles: { kinds: { rectangle: {} } } },
			handlesSection: {},
			rectangle: { center: [1200, 2400] },
			hasActiveSelection: () => true,
		};
		try {
			const size = controller.editImage('size', 5670, 2835, 'image-1', 9, 'doc-a');
			assert.equal(size.dispatched, 'unocmd');
			assert.equal(adapter.calls.sendUnoCommand[0], '.uno:TransformDialog {"TransformWidth":{"type":"unsigned long","value":5670},"TransformHeight":{"type":"unsigned long","value":2835}}');
			controller.editImage('rotateLeft', undefined, undefined, 'image-1', 9, 'doc-a');
			assert.equal(adapter.calls.sendUnoCommand[1], '.uno:TransformDialog {"TransformRotationDeltaAngle":{"type":"long","value":-9000},"TransformRotationX":{"type":"long","value":1200},"TransformRotationY":{"type":"long","value":2400}}');
			controller.editImage('rotateRight', undefined, undefined, 'image-1', 9, 'doc-a');
			assert.match(adapter.calls.sendUnoCommand[2], /TransformRotationDeltaAngle.*9000/);
			assert.deepEqual(controller.editImage('size', -1, 2835, 'image-1', 9, 'doc-a'), { dispatched: 'none', reason: 'invalid_image_size' });
			assert.deepEqual(controller.editImage('crop', undefined, undefined, 'stale-image', 9, 'doc-a'), { dispatched: 'none', reason: 'image_selection_changed' });
			assert.equal(adapter.calls.sendUnoCommand.length, 3);
		} finally {
			GraphicSelection = previousSelection;
			app.map = previousMap;
			(window as any).ThisIsTheiOSApp = previousIOS;
		}
	});
});
