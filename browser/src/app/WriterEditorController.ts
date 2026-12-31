/*
 * Writer document-editing feature controller.
 *
 * Owns UNO command dispatch and find/replace SearchItem construction. Network,
 * UNO, and document access live in a WriterEditorAdapter so the controller
 * stays pure and testable (mirrors WriterAiController's bridge/adapter split).
 */

interface WriterEditorAdapterLike {
	sendUnoCommand(command: string): void;
	getToolbarCommandValues(command: string): { [key: string]: any } | undefined;
	getDocType(): string;
	getSelectedText(): string;
	sendExecuteSearch(searchCmd: { [key: string]: any }): void;
	postMobileMessage(message: string): void;
	downloadAs(name: string, format: string, options?: string, id?: string): void;
}

interface WriterFindReplaceOptions {
	caseSensitive?: boolean;
	wholeWord?: boolean;
}

type WriterEditorRunResult =
	| { dispatched: 'unocmd'; command: string }
	| { dispatched: 'save' }
	| { dispatched: 'export'; kind: 'pdf' | 'print' | 'export' }
	| { dispatched: 'dialog'; dialog: WriterEditorDialogType }
	| { dispatched: 'findReplace' }
	| { dispatched: 'toggle'; command: string; enabled: boolean }
	| { dispatched: 'message'; message: string }
	| { dispatched: 'none'; reason: string };

interface WriterEditorSearchResult {
	executed: boolean;
	reason?: string;
	command?: number;
}

// SearchItem command / flag constants (mirror AndroidFindReplaceBridge).
const WriterEditorSearch = {
	CMD_FIND: 0,
	CMD_REPLACE: 2,
	CMD_REPLACE_ALL: 3,
	FLAG_WHOLE_WORD: 0x00000010,
} as const;

class WriterEditorController {
	private readonly adapter: WriterEditorAdapterLike;

	constructor(
		adapter: WriterEditorAdapterLike = WriterEditorController.defaultAdapter(),
	) {
		this.adapter = adapter;
	}

	static getInstance(): WriterEditorController {
		const existing =
			typeof window !== 'undefined'
				? (window as any).__coolWriterEditorController
				: null;
		if (existing instanceof WriterEditorController) {
			return existing;
		}
		const controller = new WriterEditorController();
		if (typeof window !== 'undefined') {
			(window as any).__coolWriterEditorController = controller;
			(window as any).WriterEditorController = controller;
		}
		return controller;
	}

	/** Runs a feature; returns what was dispatched so the DOM layer can react. */
	run(feature: WriterEditorFeature | null): WriterEditorRunResult {
		if (!feature) {
			return { dispatched: 'none', reason: 'missing_feature' };
		}
		const presentationQuickAction =
			this.adapter.getDocType() === 'presentation' &&
			(feature.id === 'char-quick' || feature.id === 'para-quick') &&
			feature.kind === 'command' &&
			[
				'.uno:Bold',
				'.uno:Italic',
				'.uno:Underline',
				'.uno:Strikeout',
				'.uno:LeftPara',
				'.uno:CenterPara',
				'.uno:RightPara',
				'.uno:JustifyPara',
				'.uno:DefaultBullet',
				'.uno:DefaultNumbering',
			].includes(feature.unocmd || '');
		const calcQuickAction =
			!!(window as any).ThisIsTheiOSApp &&
			this.adapter.getDocType() === 'spreadsheet' &&
			feature.id === 'char-quick' && feature.kind === 'command' &&
			['.uno:Bold', '.uno:Italic', '.uno:Underline', '.uno:Strikeout'].includes(feature.unocmd || '');
		if (!this.isWriterDocument() && !presentationQuickAction && !calcQuickAction) {
			return { dispatched: 'none', reason: 'not_writer_document' };
		}
		switch (feature.kind) {
			case 'command':
				return this.runCommand(feature);
			case 'queryCommand':
				return this.runQueryCommand(feature);
			case 'commandWithArgs':
				return this.runCommandWithArgs(feature);
			case 'save':
				return this.runSave(feature);
			case 'export':
				return this.runExport('pdf');
			case 'print':
				return this.runExport('print');
			case 'dialog':
				return { dispatched: 'dialog', dialog: feature.dialog || 'fontName' };
			case 'findReplace':
				return { dispatched: 'findReplace' };
			case 'toggle':
				return {
					dispatched: 'toggle',
					command: feature.unocmd || '',
					enabled: false,
				};
			default:
				return { dispatched: 'none', reason: 'unsupported_kind' };
		}
	}

	/**
	 * Reads a toggle command's on-state. Prefers getToolbarCommandValues, then
	 * falls back to stateChangeHandler (Android FPC toggle row semantics).
	 */
	isCommandChecked(command: string, defaultOn = false): boolean {
		const fromValues = WriterEditorController.readCheckedCommandValues(
			this.getCommandValues(command),
		);
		if (fromValues !== undefined) {
			return fromValues;
		}
		const map = (window as any).app?.map;
		const state = map?.stateChangeHandler?.getItemValue(command);
		if (state === 'true' || state === true) {
			return true;
		}
		if (state === 'false' || state === false) {
			return false;
		}
		return defaultOn;
	}

	/**
	 * Current state string of a UNO command as last reported by CO
	 * (Map.StateChanges) — e.g. `.uno:CharFontName` → the font in use at the
	 * caret. Empty string when the command has no state yet.
	 */
	getCommandState(command: string): string {
		const map = (window as any).app?.map;
		const state = map?.stateChangeHandler?.getItemValue(command);
		return typeof state === 'string' ? state.trim() : '';
	}

	/** Dispatches a toggle feature (track/show tracked changes). */
	runToggle(
		feature: WriterEditorFeature,
		enabled: boolean,
	): WriterEditorRunResult {
		if (!this.isWriterDocument()) {
			return { dispatched: 'none', reason: 'not_writer_document' };
		}
		if (feature.id === 'track-changes') {
			const result = this.trackChanges(enabled);
			if (result.dispatched === 'unocmd') {
				return { dispatched: 'toggle', command: result.command, enabled };
			}
			return result;
		}
		if (feature.id === 'show-tracked-changes') {
			const command = '.uno:ShowTrackedChanges';
			this.adapter.sendUnoCommand(command);
			return { dispatched: 'toggle', command, enabled };
		}
		if (feature.unocmd) {
			this.adapter.sendUnoCommand(feature.unocmd);
			return { dispatched: 'toggle', command: feature.unocmd, enabled };
		}
		return { dispatched: 'none', reason: 'missing_unocmd' };
	}

	static readCheckedCommandValues(
		values: { [key: string]: any } | undefined,
	): boolean | undefined {
		if (values === undefined || values === null) {
			return undefined;
		}
		if (typeof values === 'boolean') {
			return values;
		}
		if (values.checked === true || values.checked === 'true') {
			return true;
		}
		if (values.checked === false || values.checked === 'false') {
			return false;
		}
		if (values.State === true || values.State === 'true') {
			return true;
		}
		if (values.State === false || values.State === 'false') {
			return false;
		}
		return undefined;
	}

	/** Dispatches an ExecuteSearch command via the adapter. */
	runFindReplace(
		query: string,
		replaceWith: string,
		replaceAll: boolean,
		options?: WriterFindReplaceOptions,
	): WriterEditorSearchResult {
		if (!query) {
			return { executed: false, reason: 'empty_query' };
		}
		if (!this.isWriterDocument()) {
			return { executed: false, reason: 'not_writer_document' };
		}
		const command = replaceAll
			? WriterEditorSearch.CMD_REPLACE_ALL
			: WriterEditorSearch.CMD_REPLACE;
		const searchCmd = WriterEditorController.buildSearchCmd(
			query,
			replaceWith || '',
			false,
			command,
			options,
		);
		this.adapter.sendExecuteSearch(searchCmd);
		this.notifyNativeUndoRecord(
			replaceAll ? 'find_replace_all' : 'find_replace_one',
		);
		return { executed: true, command };
	}

	/** Dispatches a forward/backward find over ExecuteSearch (CMD_FIND). */
	runFind(
		query: string,
		backward: boolean,
		options?: WriterFindReplaceOptions,
	): WriterEditorSearchResult {
		if (!query) {
			return { executed: false, reason: 'empty_query' };
		}
		if (!this.isWriterDocument()) {
			return { executed: false, reason: 'not_writer_document' };
		}
		const searchCmd = WriterEditorController.buildSearchCmd(
			query,
			'',
			backward,
			WriterEditorSearch.CMD_FIND,
			options,
		);
		this.adapter.sendExecuteSearch(searchCmd);
		return { executed: true, command: WriterEditorSearch.CMD_FIND };
	}

	private notifyNativeUndoRecord(reason: string): void {
		if (!(window as any).ThisIsTheiOSApp) {
			return;
		}
		this.adapter.postMobileMessage('NATIVE_UNDO_RECORD reason=' + reason);
	}

	/** Pure SearchItem payload builder (test seam). */
	/** Applies a font-family by dispatching the CharFontName UNO command. */
	applyFontName(fontName: string): WriterEditorRunResult {
		if (!fontName) {
			return { dispatched: 'none', reason: 'empty_font' };
		}
		const command =
			'.uno:CharFontName {"CharFontName.FamilyName":{"type":"string","value":' +
			JSON.stringify(fontName) +
			'}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Applies a font size (pt) by dispatching the FontHeight UNO command. */
	applyFontSize(sizePt: string): WriterEditorRunResult {
		if (!sizePt) {
			return { dispatched: 'none', reason: 'empty_size' };
		}
		const command =
			'.uno:FontHeight {"FontHeight.Height":{"type":"float","value":' +
			JSON.stringify(sizePt) +
			'}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Inserts a table (columns x rows) via the InsertTable UNO command. */
	insertTable(columns: number, rows: number): WriterEditorRunResult {
		if (!columns || !rows || columns < 1 || rows < 1) {
			return { dispatched: 'none', reason: 'invalid_table' };
		}
		const command =
			'.uno:InsertTable {"Columns":{"type":"long","value":' +
			columns +
			'},"Rows":{"type":"long","value":' +
			rows +
			'}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Applies page margins (HMM) via PageLRMargin + PageULMargin. */
	applyMargins(
		left: number,
		right: number,
		top: number,
		bottom: number,
	): WriterEditorRunResult {
		const cmdLR =
			'.uno:PageLRMargin?Page.Left:long=' + left + '&Page.Right:long=' + right;
		const cmdUL =
			'.uno:PageULMargin?Page.Upper:long=' + top + '&Page.Lower:long=' + bottom;
		this.adapter.sendUnoCommand(cmdLR);
		this.adapter.sendUnoCommand(cmdUL);
		return { dispatched: 'unocmd', command: cmdLR };
	}

	/** Inserts a shape via a full UNO command (ImpressShapeCatalog parity). */
	insertShapeUno(command: string): WriterEditorRunResult {
		if (!command) {
			return { dispatched: 'none', reason: 'empty_shape' };
		}
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Inserts a basic shape via the BasicShapes UNO command. */
	insertShape(name: string): WriterEditorRunResult {
		if (!name) {
			return { dispatched: 'none', reason: 'empty_shape' };
		}
		return this.insertShapeUno('.uno:BasicShapes.' + name);
	}

	/** Applies a Writer paragraph style via StyleApply (FamilyName ParagraphStyles). */
	applyStyle(styleName: string): WriterEditorRunResult {
		if (!styleName) {
			return { dispatched: 'none', reason: 'empty_style' };
		}
		const command =
			'.uno:StyleApply {"Style":{"type":"string","value":' +
			JSON.stringify(styleName) +
			'},"FamilyName":{"type":"string","value":"ParagraphStyles"}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Applies a page watermark. Empty text removes it (matches Android). */
	applyWatermark(
		text: string,
		angle: number,
		transparency: number,
		font?: string,
	): WriterEditorRunResult {
		const safeText = text || '';
		const safeAngle = Math.max(0, Math.min(360, angle | 0));
		const safeTransparency = Math.max(0, Math.min(100, transparency | 0));
		const safeFont = font || 'Noto Serif CJK SC';
		const command =
			'.uno:Watermark {"Text":{"type":"string","value":' +
			JSON.stringify(safeText) +
			'},"Font":{"type":"string","value":' +
			JSON.stringify(safeFont) +
			'},"Angle":{"type":"long","value":' +
			safeAngle +
			'},"Transparency":{"type":"long","value":' +
			safeTransparency +
			'},"Color":{"type":"long","value":12632256}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Applies a paper format preset via AttributePageSize PaperFormat:short. */
	applyPageOrientation(landscape: boolean): WriterEditorRunResult {
		const command =
			'.uno:Orientation?isLandscape:bool=' + (landscape ? 'true' : 'false');
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Inserts or sets a hyperlink at the selection (Android LOActivity.insertHyperlink). */
	insertHyperlink(displayText: string, url: string): WriterEditorRunResult {
		const targetUrl = (url || '').trim();
		if (!targetUrl) {
			return { dispatched: 'none', reason: 'empty_url' };
		}
		let text = (displayText || '').trim();
		if (!text) {
			text = targetUrl;
		}
		let command =
			'.uno:SetHyperlink {"Hyperlink.Text":{"type":"string","value":' +
			JSON.stringify(text) +
			'},"Hyperlink.URL":{"type":"string","value":' +
			JSON.stringify(targetUrl) +
			'}';
		if (text !== targetUrl) {
			command +=
				',"Hyperlink.ReplacementText":{"type":"string","value":' +
				JSON.stringify(text) +
				'}';
		}
		command += '}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	applyPaperFormat(formatShort: string): WriterEditorRunResult {
		if (!formatShort) {
			return { dispatched: 'none', reason: 'empty_paper' };
		}
		const command = '.uno:AttributePageSize?PaperFormat:short=' + formatShort;
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/**
	 * Applies a custom paper size via AttributePageSize width/height (HMM).
	 * cm is rounded like Android PaperSizePickerController.cmToHmm (L322-324).
	 */
	applyCustomPaperSize(
		widthCm: number,
		heightCm: number,
	): WriterEditorRunResult {
		if (!widthCm || !heightCm || widthCm <= 0 || heightCm <= 0) {
			return { dispatched: 'none', reason: 'invalid_paper_size' };
		}
		const widthHmm = Math.round(widthCm * 1000);
		const heightHmm = Math.round(heightCm * 1000);
		const command =
			'.uno:AttributePageSize?AttributePageSize.Width:long=' +
			widthHmm +
			'&AttributePageSize.Height:long=' +
			heightHmm;
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Enables or disables change tracking (Android TOGGLE semantics). */
	trackChanges(enabled: boolean): WriterEditorRunResult {
		const command = enabled
			? '.uno:TrackChangesInAllViews'
			: '.uno:TrackChanges?TrackChanges:bool=false';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/**
	 * Inserts a chart of the given unoChartType via InsertObjectChart.
	 * JSON args mirror Android CalcChartTypeMapper.buildInsertChartJson
	 * (L56-73): empty RangeList, ChartTemplate when required, curve style for
	 * the curved-line variant.
	 */
	insertChart(unoChartType: string): WriterEditorRunResult {
		if (
			!unoChartType ||
			!WriterEditorCatalog.chartTemplateService(unoChartType)
		) {
			return { dispatched: 'none', reason: 'unknown_chart_type' };
		}
		const calc = (window as any).ThisIsTheiOSApp && this.adapter.getDocType() === 'spreadsheet';
		const range = calc ? CalcAiContext.chartRange(CalcAiContext.getSelectedRange()) : '';
		if (calc && !range) return { dispatched: 'none', reason: 'empty_range' };
		const args: { [key: string]: any } = {
			RangeList: { type: 'string', value: range },
			InNewTable: { type: 'boolean', value: false },
		};
		if (WriterEditorCatalog.needsChartTemplate(unoChartType)) {
			args['ChartTemplate'] = {
				type: 'string',
				value: WriterEditorCatalog.chartTemplateService(unoChartType),
			};
			const curveStyle = WriterEditorCatalog.chartCurveStyle(unoChartType);
			if (curveStyle >= 0) {
				args['ChartCurveStyle'] = { type: 'int32', value: curveStyle };
			}
		}
		const command = '.uno:InsertObjectChart ' + JSON.stringify(args);
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/**
	 * Applies a font color (0xRRGGBB) via FontColor.Color long arg.
	 * Matches Android buildColorUnoCommand (BottomToolbarController L845-847).
	 */
	applyFontColor(rgb: number): WriterEditorRunResult {
		if ((window as any).ThisIsTheiOSApp && ['spreadsheet', 'presentation'].includes(this.adapter.getDocType())) {
			const command = '.uno:Color {"Color.Color":{"type":"long","value":' + rgb + '}}';
			this.adapter.sendUnoCommand(command);
			return { dispatched: 'unocmd', command };
		}
		const command =
			'.uno:FontColor {"FontColor.Color":{"type":"long","value":' + rgb + '}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/**
	 * Applies a text-highlight/background color (0xRRGGBB) via
	 * CharBackColor.Color long arg (Android highlight color picker L750-752).
	 */
	applyHighlightColor(rgb: number): WriterEditorRunResult {
		if ((window as any).ThisIsTheiOSApp && this.adapter.getDocType() === 'spreadsheet') {
			return CalcTextFormatBridge.apply('highlight', rgb)
				? { dispatched: 'message', message: 'CALC_TEXT_FORMAT' }
				: { dispatched: 'none', reason: 'calc_text_format_not_applied' };
		}
		const command =
			'.uno:CharBackColor {"CharBackColor.Color":{"type":"long","value":' +
			rgb +
			'}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Inserts an image as base64 over the mobile insertfile channel. */
	insertImage(fileName: string, dataBase64: string): WriterEditorRunResult {
		if (!dataBase64) {
			return { dispatched: 'none', reason: 'empty_image' };
		}
		const message =
			'insertfile name=' + fileName + ' type=graphic data=' + dataBase64;
		this.adapter.postMobileMessage(message);
		return { dispatched: 'message', message };
	}

	/** Asks native iOS to open PHPicker for image insert. */
	requestNativeImagePicker(): WriterEditorRunResult {
		this.adapter.postMobileMessage('WRITER_OPEN_IMAGE_PICKER');
		return { dispatched: 'message', message: 'WRITER_OPEN_IMAGE_PICKER' };
	}

	/** Asks native iOS to open the camera for image insert. */
	requestNativeCamera(): WriterEditorRunResult {
		this.adapter.postMobileMessage('WRITER_OPEN_IMAGE_CAMERA');
		return { dispatched: 'message', message: 'WRITER_OPEN_IMAGE_CAMERA' };
	}

	/** Opens the core size dialog or dispatches an image operation. */
	static isEditableImageSelection(): boolean {
		const docType = app.map.getDocType();
		const info = GraphicSelection.extraInfo;
		if (docType === 'text') return !!info?.isWriterGraphic;
		// Calc and Impress expose SdrObjKind::Graphic, not the Writer fly-frame flag.
		return !!(window.ThisIsTheiOSApp || window.ThisIsTheAndroidApp) &&
			(docType === 'presentation' || docType === 'spreadsheet') &&
			Number(info?.type) === 22;
	}

	editImage(
		action: 'size' | 'rotateLeft' | 'rotateRight' | 'crop',
		widthTwips?: number,
		heightTwips?: number,
		expectedSelectionId?: string,
		expectedViewId?: number,
		expectedDocument?: string,
	): WriterEditorRunResult {
		const selection = GraphicSelection.extraInfo;
		const handles = GraphicSelection.handlesSection;
		if (!(window.ThisIsTheiOSApp || window.ThisIsTheAndroidApp) || !app.map.isEditMode() ||
			!GraphicSelection.hasActiveSelection() || !WriterEditorController.isEditableImageSelection() || !handles || !GraphicSelection.rectangle ||
			!selection.handles?.kinds?.rectangle || String(selection.id) !== expectedSelectionId ||
			app.map._docLayer._viewId !== expectedViewId || app.map.options.doc !== expectedDocument) {
			return { dispatched: 'none', reason: 'image_selection_changed' };
		}
		// Android JsonToPropertyValues and LOK Calc/Impress TransformDialog both
		// read signed 32-bit twips. iOS Writer still uses unsigned long.
		const signedDimension = !!window.ThisIsTheAndroidApp ||
			(!!window.ThisIsTheiOSApp && app.map.getDocType() !== 'text');
		const dimensionType = signedDimension ? 'long' : 'unsigned long';
		const maxDimension = signedDimension ? 0x7fffffff : 0xffffffff;
		if (action === 'size' && (selection.isResizable === false || typeof widthTwips !== 'number' ||
			typeof heightTwips !== 'number' || !Number.isInteger(widthTwips) ||
			!Number.isInteger(heightTwips) || widthTwips <= 0 || heightTwips <= 0 ||
			widthTwips > maxDimension || heightTwips > maxDimension)) {
			return { dispatched: 'none', reason: 'invalid_image_size' };
		}
		if ((action === 'rotateLeft' || action === 'rotateRight') && selection.isRotatable === false) {
			return { dispatched: 'none', reason: 'image_not_rotatable' };
		}
		if (action === 'crop' && selection.isResizable === false) {
			return { dispatched: 'none', reason: 'image_not_croppable' };
		}
		let command = '.uno:Crop';
		if (action === 'size') {
			command = '.uno:TransformDialog ' + JSON.stringify({
				TransformWidth: { type: dimensionType, value: widthTwips },
				TransformHeight: { type: dimensionType, value: heightTwips },
			});
		} else if (action === 'rotateLeft' || action === 'rotateRight') {
			const center = GraphicSelection.rectangle.center;
			const delta = action === 'rotateLeft' ? -9000 : 9000;
			command = '.uno:TransformDialog ' + JSON.stringify({
				TransformRotationDeltaAngle: { type: 'long', value: delta },
				TransformRotationX: { type: 'long', value: center[0] },
				TransformRotationY: { type: 'long', value: center[1] },
			});
		}
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Inserts a Writer comment via InsertAnnotation Author/Text args. */
	insertComment(text: string, author?: string): WriterEditorRunResult {
		const content = (text || '').trim();
		if (!content) {
			return { dispatched: 'none', reason: 'empty_comment' };
		}
		const safeAuthor = (author || '用户昵称').trim() || '用户昵称';
		const command =
			'.uno:InsertAnnotation {"Author":{"type":"string","value":' +
			JSON.stringify(safeAuthor) +
			'},"Text":{"type":"string","value":' +
			JSON.stringify(content) +
			'}}';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	/** Saves-as by dispatching a downloadas message (iOS picks the destination). */
	saveAs(format: string): WriterEditorRunResult {
		if (!format) {
			return { dispatched: 'none', reason: 'empty_format' };
		}
		const message =
			'downloadas name=document.' + format + ' format=' + format + ' id=saveas';
		this.adapter.postMobileMessage(message);
		return { dispatched: 'message', message };
	}

	/** Exports the document in the given format (iOS document picker). */
	exportAs(format: string): WriterEditorRunResult {
		if (!format) {
			return { dispatched: 'none', reason: 'empty_format' };
		}
		const message = 'downloadas name=export.' + format + ' format=' + format;
		this.adapter.postMobileMessage(message);
		return { dispatched: 'export', kind: format === 'pdf' ? 'pdf' : 'export' };
	}

	static buildSearchCmd(
		text: string,
		replaceString: string,
		backward: boolean,
		command: number,
		options?: WriterFindReplaceOptions,
	): { [key: string]: any } {
		let flags = 0;
		if (options && options.wholeWord) {
			flags |= WriterEditorSearch.FLAG_WHOLE_WORD;
		}
		return {
			'SearchItem.SearchString': { type: 'string', value: text },
			'SearchItem.ReplaceString': { type: 'string', value: replaceString },
			'SearchItem.Backward': { type: 'boolean', value: backward },
			'SearchItem.Command': { type: 'long', value: command },
			'SearchItem.SearchFlags': { type: 'long', value: flags },
			'SearchItem.TransliterateFlags': { type: 'long', value: options && options.caseSensitive ? 0 : 0x100 },
		};
	}

	getCommandValues(command: string): { [key: string]: any } | undefined {
		return this.adapter.getToolbarCommandValues(command);
	}

	getSelectedText(): string {
		return this.adapter.getSelectedText();
	}

	isWriterDocument(): boolean {
		return this.adapter.getDocType() === 'text';
	}

	private runCommand(feature: WriterEditorFeature): WriterEditorRunResult {
		const command = feature.unocmd || '';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	private runQueryCommand(feature: WriterEditorFeature): WriterEditorRunResult {
		const command = (feature.unocmd || '') + (feature.queryParams || '');
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	private runCommandWithArgs(
		feature: WriterEditorFeature,
	): WriterEditorRunResult {
		const command =
			(feature.unocmd || '') +
			(feature.args ? ' ' + JSON.stringify(feature.args) : '');
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'unocmd', command };
	}

	private runSave(feature: WriterEditorFeature): WriterEditorRunResult {
		const command = feature.unocmd || '.uno:Save';
		this.adapter.sendUnoCommand(command);
		return { dispatched: 'save' };
	}

	private runExport(kind: 'pdf' | 'print'): WriterEditorRunResult {
		if (kind === 'print') {
			this.adapter.downloadAs('print.pdf', 'pdf', '', 'print');
		} else {
			this.adapter.downloadAs('document.pdf', 'pdf');
		}
		return { dispatched: 'export', kind };
	}

	private static impressStates: { key: string; layer: any; values: Record<string, string> } | null = null;
	private static impressStateSerial = 0;
	private static impressStatePending: { id: string; key: string; layer: any; timer: number } | null = null;

	private static impressShapeStateTarget(): any {
		const map = (window as any).app?.map;
		if (!(window as any).ThisIsTheiOSApp || map?.getDocType?.() !== 'presentation' || typeof NativeBridge === 'undefined') return null;
		const text = typeof TextSelections !== 'undefined' && TextSelections.isActive() || !!(window as any).app?.file?.textCursor?.visible;
		const selectionId = text ? 'text' : typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection() ? String(GraphicSelection.extraInfo?.id || '') : '';
		const viewId = map._docLayer?._viewId, part = map._docLayer?._selectedPart;
		if ((!text && !/^\d{1,20}$/.test(selectionId)) || !Number.isInteger(viewId) || !Number.isInteger(part)) return null;
		const documentSessionId = NativeBridge.getInstance().getDocumentSessionId();
		const rangeKey = text && typeof TextSelections !== 'undefined' ? TextSelections.formatStateKey() : '';
		return { map, layer: map._docLayer, viewId, part, selectionId, documentSessionId,
			key: [documentSessionId, viewId, part, selectionId, rangeKey].join(':') };
	}

	static impressShapeState(command: string): string | undefined {
		const target = this.impressShapeStateTarget();
		const saved = this.impressStates;
		return target && saved && saved.key === target.key && saved.layer === target.layer
			? saved.values[command] : target ? 'mixed' : undefined;
	}

	static requestImpressShapeStates(): void {
		const target = this.impressShapeStateTarget();
		if (!target || typeof (window as any).postMobileMessage !== 'function') return;
		const pending = this.impressStatePending;
		if (pending && pending.key === target.key && pending.layer === target.layer) return;
		if (pending) window.clearTimeout(pending.timer);
		const id = 'impress-state-' + ++this.impressStateSerial;
		const timer = window.setTimeout(() => {
			if (this.impressStatePending?.id === id) this.impressStatePending = null;
		}, 2000);
		this.impressStatePending = { id, key: target.key, layer: target.layer, timer };
		(window as any).postMobileMessage('IMPRESS_SHAPE_FORMAT_STATE ' + JSON.stringify({
			requestId: id, documentSessionId: target.documentSessionId,
			viewId: target.viewId, part: target.part, selectionId: target.selectionId,
		}));
	}

	static onImpressShapeStates(result: any): void {
		const pending = this.impressStatePending;
		if (!pending || result?.requestId !== pending.id) return;
		window.clearTimeout(pending.timer);
		this.impressStatePending = null;
		const target = this.impressShapeStateTarget();
		if (!result.success || !target || target.key !== pending.key || target.layer !== pending.layer ||
			result.documentSessionId !== target.documentSessionId || result.selectionId !== target.selectionId ||
			result.viewId !== target.viewId || result.part !== target.part) {
			// Handle/caret callbacks may settle after this read was sent. Reject
			// the stale range, then hydrate the current one without another tap.
			if (target && target.layer === pending.layer && target.documentSessionId === result.documentSessionId &&
				target.key !== pending.key) this.requestImpressShapeStates();
			return;
		}
		const values: Record<string, string> = {};
		for (const command of ['.uno:Bold', '.uno:Italic', '.uno:Underline', '.uno:Strikeout']) {
			const state = result.states?.[command];
			if (state !== 'true' && state !== 'false' && state !== 'mixed') return;
			values[command] = state;
		}
		for (const command of ['.uno:Shadowed', '.uno:CharBackColor', '.uno:SuperScript', '.uno:SubScript']) {
			const state = result.states?.[command];
			values[command] = state === 'true' || state === 'false' ? state : 'mixed';
		}
		const color = result.states?.['.uno:Color'];
		values['.uno:Color'] = typeof color === 'string' && /^-?\d+$/.test(color) && Number(color) >= -1 && Number(color) <= 0xffffff ? color : 'mixed';
		this.impressStates = { key: target.key, layer: target.layer, values };
		target.map.fire?.('impresscharacterstatechanged');
	}

	static onImpressShapeFormatResult(result: any): boolean {
		const target = this.impressShapeStateTarget();
		// Native text formatting has no shape id. Merge only the changed value
		// while waiting for the authoritative readback, keeping the swatch
		// stable when a neighboring character toggle changes.
		const text = !result.selectionId && target?.selectionId === 'text';
		if (!result.success || !target || result.documentSessionId !== target.documentSessionId ||
			(!text && result.selectionId !== target.selectionId) ||
			result.viewId !== target.viewId || result.part !== target.part) return false;
		if (this.impressStatePending) window.clearTimeout(this.impressStatePending.timer);
		this.impressStatePending = null;
		const saved = this.impressStates;
		const values = saved && saved.key === target.key && saved.layer === target.layer
			? { ...saved.values } : {};
		if (result.command === '.uno:Color') {
			if (Number.isInteger(result.color)) values[result.command] = String(result.color);
		} else {
			values[result.command] = String(result.enabled);
		}
		this.impressStates = { key: target.key, layer: target.layer, values };
		target.map.fire?.('impresscharacterstatechanged');
		this.requestImpressShapeStates();
		return true;
	}

	/** Core decides whether to format a shape, text range or insertion caret. */
	static applyImpressShapeCharacter(command: string): boolean {
		const map = (window as any).app?.map;
		if (!(window as any).ThisIsTheiOSApp || map?.getDocType?.() !== 'presentation') return false;
		let color: number | undefined;
		if (command.startsWith('.uno:Color ')) {
			try { color = JSON.parse(command.slice(command.indexOf(' ')))['Color.Color']?.value; }
			catch (_) { return false; }
			if (!Number.isInteger(color) || color! < 0 || color! > 0xffffff) return false;
			command = '.uno:Color';
		}
		if (['.uno:Bold', '.uno:Italic', '.uno:Underline', '.uno:Strikeout'].indexOf(command) >= 0 &&
			typeof (window as any).postMobileDebug === 'function') {
			try {
				(window as any).postMobileDebug('impress_format_diag ' + JSON.stringify({
					command, viewId: map._docLayer?._viewId, part: map._docLayer?._selectedPart,
					graphic: typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection(),
					selectionId: typeof GraphicSelection !== 'undefined' ? GraphicSelection.extraInfo?.id : null,
					text: typeof TextSelections !== 'undefined' && TextSelections.isActive(),
					cursor: !!(window as any).app?.file?.textCursor?.visible,
					partsFocused: !!map._docLayer?._preview?.partsFocused,
					selectionType: map._clip?._selectionType,
				}));
			} catch (_) { /* Diagnostics must not change formatting behavior. */ }
		}
		if (['.uno:Bold', '.uno:Italic', '.uno:Underline', '.uno:Strikeout', '.uno:Color'].indexOf(command) < 0 ||
			typeof NativeBridge === 'undefined' || typeof (window as any).postMobileMessage !== 'function' ||
			!Number.isInteger(map._docLayer?._viewId)) return false;
		// A toolbar can outlive Core's marked-object list. Preserve the identity
		// of the visible box, never infer a target from its screen coordinates.
		const wholeShape = typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection() &&
			!(typeof TextSelections !== 'undefined' && TextSelections.isActive()) &&
			!(window as any).app?.file?.textCursor?.visible;
		const selectionId = wholeShape ? String(GraphicSelection.extraInfo?.id || '') : '';
		(window as any).postMobileMessage('IMPRESS_SHAPE_FORMAT ' + JSON.stringify({
			command, color, viewId: map._docLayer._viewId, part: map._docLayer._selectedPart,
			selectionId,
			documentSessionId: NativeBridge.getInstance().getDocumentSessionId(),
		}));
		return true;
	}

	private static defaultAdapter(): WriterEditorAdapterLike {
		return {
			sendUnoCommand(command: string): void {
				const map = (window as any).app?.map;
				if (map && typeof map.sendUnoCommand === 'function') {
					if (!WriterEditorController.applyImpressShapeCharacter(command)) map.sendUnoCommand(command);
				}
			},
			getToolbarCommandValues(
				command: string,
			): { [key: string]: any } | undefined {
				const map = (window as any).app?.map;
				if (map && typeof map.getToolbarCommandValues === 'function') {
					return map.getToolbarCommandValues(command);
				}
				return undefined;
			},
			getDocType(): string {
				const map = (window as any).app?.map;
				if (map && typeof map.getDocType === 'function') {
					return map.getDocType();
				}
				return '';
			},
			getSelectedText(): string {
				if (typeof MobileAiBridge !== 'undefined') {
					return MobileAiBridge.getInstance().getSelectedText();
				}
				return '';
			},
			sendExecuteSearch(searchCmd: { [key: string]: any }): void {
				const socket = (window as any).app?.socket;
				if (socket && typeof socket.sendMessage === 'function') {
					socket.sendMessage(
						'uno .uno:ExecuteSearch ' + JSON.stringify(searchCmd),
					);
				}
			},
			postMobileMessage(message: string): void {
				const poster = (window as any).postMobileMessage;
				if (typeof poster === 'function') {
					poster(message);
				}
			},
			downloadAs(
				name: string,
				format: string,
				options?: string,
				id?: string,
			): void {
				const map = (window as any).app?.map;
				if (map && typeof map.downloadAs === 'function') {
					map.downloadAs(name, format, options, id);
				}
			},
		};
	}
}

type IosFontCommand = '.uno:CharFontName' | '.uno:FontHeight';

/** A provisional picker label for the current selection until its UNO state arrives. */
class IosFontPickerState {
	private readonly picks = new Map<IosFontCommand, {
		label: string;
		value: string;
		previous: Set<string> | null;
	}>();
	private map: any = null;
	private selection = '';
	private layer: unknown;
	private readonly refresh: () => void;

	constructor(refresh: () => void) {
		this.refresh = refresh;
	}

	private static normalized(command: IosFontCommand, value: unknown): string {
		if (typeof value !== 'string' && typeof value !== 'number') return '';
		const text = String(value).trim();
		if (command === '.uno:FontHeight') {
			const points = parseFloat(text);
			return Number.isFinite(points) && points > 0 ? String(points) : '';
		}
		if (!text || /^(disabled|enabled)$/i.test(text)) return '';
		return WriterEditorCatalog.aliasFont(text).toLowerCase();
	}

	private selectionKey(): string {
		// Formatting can move and resize the caret and the selection markers.
		// Use the actual editing context here and watch user navigation separately.
		return JSON.stringify([
			this.map?._docLayer?._selectedPart,
			typeof GraphicSelection !== 'undefined' && GraphicSelection.hasActiveSelection()
				? GraphicSelection.extraInfo?.id : null,
			typeof TextSelections !== 'undefined' && TextSelections.isActive(),
		]);
	}

	private sameSelection(): boolean {
		return this.map === (window as any).app?.map &&
			this.layer === this.map?._docLayer &&
			this.selection === this.selectionKey();
	}

	private rawState(command: IosFontCommand): unknown {
		return (window as any).app?.map?.stateChangeHandler?.getItemValue(command);
	}

	label(command: IosFontCommand): string {
		const pick = this.picks.get(command);
		if (pick && this.sameSelection()) return pick.label;
		const raw = this.rawState(command);
		if (!IosFontPickerState.normalized(command, raw)) return '';
		const state = String(raw).trim();
		return command === '.uno:FontHeight'
			? WriterEditorCatalog.charHeightLabelFor(state) || state
			: state;
	}

	pick(command: IosFontCommand, label: string, value: string): void {
		const map = (window as any).app?.map;
		// On iOS Impress, map.isEditMode() may briefly report false while the
		// native function sheet is open even though UNO formatting is accepted.
		// Do not discard the first pick in that transient state: doing so made the
		// label refresh only after the user selected the same font a second time.
		if (!map?.on) return;
		if (!this.sameSelection()) this.close();
		if (!this.map) {
			this.map = map;
			this.layer = map._docLayer;
			this.selection = this.selectionKey();
			map.on('commandstatechanged', this.onState);
			map.on('commandresult', this.onResult);
			map.on('impresscharacterselectionchanged updateparts updatepermission', this.onSelectionChanged);
			map.on('docloaded', this.invalidate);
			document.addEventListener('pointerdown', this.onDocumentPointer, true);
			document.addEventListener('keydown', this.onDocumentKey, true);
		}
		const previousPick = this.picks.get(command);
		const previous = new Set(previousPick?.previous);
		previous.add(IosFontPickerState.normalized(command, this.rawState(command)));
		if (previousPick) previous.add(previousPick.value);
		this.picks.set(command, {
			label, value: IosFontPickerState.normalized(command, value), previous,
		});
		this.refresh();
	}

	private readonly onState = (event: any) => {
		const command = event?.commandName as IosFontCommand;
		const pick = this.picks.get(command);
		if (!pick) return;
		const state = IosFontPickerState.normalized(command, event.state);
		if (!this.sameSelection()) {
			this.invalidate();
			return;
		}
		if (state === pick.value) {
			pick.previous = null;
			return;
		}
		// A queued callback can still describe the previous pick or the cached
		// value from before the user acted. Keep the newest pick until it settles.
		if (pick.previous?.has(state)) return;
		this.picks.delete(command);
		this.refresh();
	};

	private readonly onSelectionChanged = () => {
		if (!this.sameSelection())
			this.invalidate();
	};

	private readonly onDocumentPointer = (event: PointerEvent) => {
		if ((event.target as Element)?.closest?.('#document-container')) this.invalidate();
	};

	private readonly onDocumentKey = (event: KeyboardEvent) => {
		if (/^(Arrow(Up|Down|Left|Right)|Home|End|PageUp|PageDown)$/.test(event.key))
			this.invalidate();
	};

	private readonly onResult = (event: any) => {
		const command = event?.commandName;
		if (command === '.uno:Undo' || command === '.uno:Redo') {
			this.invalidate();
		} else if (event?.success === false && this.picks.delete(command)) {
			this.refresh();
		}
	};

	private readonly invalidate = () => {
		const hadPicks = this.picks.size > 0;
		this.close();
		if (hadPicks) this.refresh();
	};

	close(): void {
		this.picks.clear();
		if (!this.map) return;
		this.map.off('commandstatechanged', this.onState);
		this.map.off('commandresult', this.onResult);
		this.map.off('impresscharacterselectionchanged updateparts updatepermission', this.onSelectionChanged);
		this.map.off('docloaded', this.invalidate);
		document.removeEventListener('pointerdown', this.onDocumentPointer, true);
		document.removeEventListener('keydown', this.onDocumentKey, true);
		this.map = null;
		this.layer = null;
	}

	static selectedFont(options: WriterChooseOption[], current: string): string {
		const value = IosFontPickerState.normalized('.uno:CharFontName', current);
		return options.find((option) => option.label === current)?.label ||
			options.find((option) =>
				IosFontPickerState.normalized('.uno:CharFontName', option.value) === value
			)?.label || current;
	}
}

if (typeof window !== 'undefined') {
	WriterEditorController.getInstance();
	(window as any).ImpressCharacterStateBridge = {
		onResult: (result: any) => WriterEditorController.onImpressShapeStates(result),
		onFormatResult: (result: any) => WriterEditorController.onImpressShapeFormatResult(result),
	};
}
