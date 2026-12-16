/*
 * Shared AI facade for mobile Browser code.
 *
 * The facade owns the v1 envelope and request/session filtering. Native
 * implementations own networking, storage and UI; this file must never carry
 * an API key or an Authorization header.
 */

interface MobileAiRequestPayload {
	requestId?: string;
	documentSessionId?: string;
	taskType?: string;
	modelMode?: string;
	selection?: string;
	history?: any[];
	context?: { [key: string]: any };
	docQaFirstTurn?: boolean;
	[key: string]: any;
}

interface MobileAiEventListener {
	(message: NativeBridgeEnvelope): void;
}

class MobileAiBridge {
	static readonly WRITER_P0_TASK_TYPES = WriterAiCatalog.P0_TASK_TYPES;

	private static instance: MobileAiBridge | null = null;
	private readonly nativeBridge: NativeBridge;
	private readonly listeners: MobileAiEventListener[] = [];
	private readonly activeRequests: { [requestId: string]: string } = {};
	private readonly unsubscribeNative: () => void;

	private constructor(nativeBridge: NativeBridge) {
		this.nativeBridge = nativeBridge;
		this.unsubscribeNative = nativeBridge.subscribe((message) => {
			this.handleNativeMessage(message);
		});
	}

	static getInstance(): MobileAiBridge {
		if (!MobileAiBridge.instance) {
			MobileAiBridge.instance = new MobileAiBridge(NativeBridge.getInstance());
			if (typeof window !== 'undefined') {
				(window as any).MobileAiBridge = MobileAiBridge.instance;
				// Keep the Java callback name stable while Android migrates.
				if (!(window as any).__coolAiBridge) {
					(window as any).__coolAiBridge = MobileAiBridge.instance;
				}
			}
		}
		return MobileAiBridge.instance;
	}

	request(payload: MobileAiRequestPayload = {}): string {
		const requestId = payload.requestId || NativeBridge.createId('request');
		const documentSessionId =
			payload.documentSessionId || this.nativeBridge.getDocumentSessionId();
		const requestPayload: MobileAiRequestPayload = {
			...payload,
			requestId,
			documentSessionId,
		};
		this.activeRequests[requestId] = documentSessionId;

		const envelope: NativeBridgeEnvelope = {
			protocolVersion: NativeBridge.PROTOCOL_VERSION,
			channel: 'native',
			type: 'ai.request',
			requestId,
			documentSessionId,
			targetPlatform: 'any',
			payload: requestPayload as { [key: string]: any },
		};
		const legacyRequestPayload = this.legacyRequestPayload(requestPayload);
		const legacyPosted = this.isAndroid()
			? this.postLegacy('ai.request', legacyRequestPayload, requestId)
			: false;
		const nativePosted = this.nativeBridge.postMessage(envelope);
		if (!legacyPosted && !nativePosted) {
			delete this.activeRequests[requestId];
			// Report asynchronously: callers store the returned requestId after this
			// method returns, and they must see the failure to leave the loading state.
			Promise.resolve().then(() =>
				this.emitLocal({
					protocolVersion: NativeBridge.PROTOCOL_VERSION,
					channel: 'native',
					type: 'ai.error',
					requestId,
					documentSessionId,
					payload: { message: 'AI 请求发送失败，请检查连接后重试' },
				}),
			);
		}
		return requestId;
	}

	cancel(requestId: string): boolean {
		if (!requestId) {
			return false;
		}
		const documentSessionId =
			this.activeRequests[requestId] ||
			this.nativeBridge.getDocumentSessionId();
		const envelope: NativeBridgeEnvelope = {
			protocolVersion: NativeBridge.PROTOCOL_VERSION,
			channel: 'native',
			type: 'ai.cancel',
			requestId,
			documentSessionId,
			targetPlatform: 'any',
			payload: {},
		};
		const legacyPosted = this.isAndroid()
			? this.postLegacy('ai.cancel', { requestId }, requestId)
			: false;
		if (this.nativeBridge.postMessage(envelope)) {
			return true;
		}
		return legacyPosted;
	}

	accept(requestId: string, text: string): boolean {
		if (!requestId || !text) {
			return false;
		}
		const documentSessionId =
			this.activeRequests[requestId] ||
			this.nativeBridge.getDocumentSessionId();
		const payload = { requestId, text };
		const envelope: NativeBridgeEnvelope = {
			protocolVersion: NativeBridge.PROTOCOL_VERSION,
			channel: 'native',
			type: 'ai.accept',
			requestId,
			documentSessionId,
			targetPlatform: 'any',
			payload,
		};
		const legacyPosted = this.isAndroid()
			? this.postLegacy('ai.accept', payload, requestId)
			: false;
		if (this.nativeBridge.postMessage(envelope)) {
			return true;
		}
		return legacyPosted;
	}

	isAvailable(): boolean {
		return this.nativeBridge.isAvailable() || this.isAndroid();
	}

	subscribe(listener: MobileAiEventListener): () => void {
		this.listeners.push(listener);
		return () => {
			const index = this.listeners.indexOf(listener);
			if (index >= 0) {
				this.listeners.splice(index, 1);
			}
		};
	}

	onNativeEvent(event: NativeBridgeEnvelope | { [key: string]: any }): void {
		if (!event) {
			return;
		}
		if (
			(event as NativeBridgeEnvelope).protocolVersion ===
			NativeBridge.PROTOCOL_VERSION
		) {
			this.nativeBridge.onMessage(event as NativeBridgeEnvelope);
			return;
		}
		const legacyEvent = event as { [key: string]: any };
		if (typeof legacyEvent.type !== 'string') {
			return;
		}
		this.nativeBridge.onMessage({
			protocolVersion: NativeBridge.PROTOCOL_VERSION,
			channel: 'native',
			type: legacyEvent.type,
			requestId: legacyEvent.requestId,
			documentSessionId:
				legacyEvent.documentSessionId ||
				this.activeRequests[legacyEvent.requestId] ||
				undefined,
			payload: legacyEvent,
		});
	}

	loadConversationHistory(
		mode: 'doc_qa' | 'chat',
	): Promise<MobileAiConversationMessage[]> {
		return this.postConversationMessage('ai.conversation.load', { mode }).then(
			(payload) => this.normalizeConversationMessages(payload?.messages),
		);
	}

	saveConversationHistory(
		mode: 'doc_qa' | 'chat',
		messages: MobileAiConversationMessage[],
	): Promise<void> {
		return this.postConversationMessage('ai.conversation.save', {
			mode,
			messages: messages.map((message) => ({ ...message })),
		}).then(() => undefined);
	}

	clearConversationHistory(mode: 'doc_qa' | 'chat'): Promise<void> {
		return this.postConversationMessage('ai.conversation.clear', {
			mode,
			all: false,
		}).then(() => undefined);
	}

	conversationPersistenceAvailable(): boolean {
		return this.nativeBridge.isAvailable();
	}

	getSelectedText(): string {
		try {
			const docLayer = (window as any).app?.map?._docLayer;
			if (
				docLayer &&
				typeof docLayer._selectedTextContent === 'string' &&
				docLayer._selectedTextContent
			) {
				return MobileAiDocumentExtractor.toPlainText(
					docLayer._selectedTextContent,
				);
			}
			const clip = (window as any).app?.map?._clip;
			if (clip) {
				if (
					typeof clip._selectionPlainTextContent === 'string' &&
					clip._selectionPlainTextContent
				) {
					return clip._selectionPlainTextContent.trim();
				}
				if (
					typeof clip._selectionContent === 'string' &&
					clip._selectionContent
				) {
					const plain = MobileAiDocumentExtractor.toPlainText(
						clip._selectionContent,
					);
					if (plain) {
						return plain;
					}
				}
			}
			const selection = window.getSelection();
			if (selection && selection.toString && selection.toString().trim()) {
				return selection.toString().trim();
			}
		} catch (_error) {
			// Selection is best effort and must not break document editing.
		}
		return '';
	}

	/**
	 * Returns the document context identity used by document Q&A.
	 * Calc changes this identity when the active sheet changes; text and
	 * presentation documents keep one stable identity for the open document.
	 */
	getDocumentContextKey(): string {
		try {
			const map = (window as any).app?.map;
			const docLayer = map?._docLayer;
			const docType = map?.getDocType?.() || docLayer?._docType || 'document';
			if (docType !== 'spreadsheet') {
				return String(docType);
			}
			const part = Number.isFinite(Number(docLayer?._selectedPart))
				? Number(docLayer._selectedPart)
				: 0;
			const names = Array.isArray(docLayer?._partNames)
				? docLayer._partNames
				: [];
			const name = typeof names[part] === 'string' ? names[part] : '';
			return 'spreadsheet:' + part + ':' + name;
		} catch (_error) {
			return '';
		}
	}

	getSelectedTextAsync(preserveWhitespace = false): Promise<string> {
		const current = this.getSelectedText();
		if (this.isSpreadsheetDocument()) {
			return this.requestSelectionViaSocket(current);
		}
		if (
			typeof window !== 'undefined' &&
			(window as any).ThisIsTheiOSApp &&
			this.nativeBridge.isAvailable()
		) {
			return this.requestSelectionViaNative(preserveWhitespace).then((text) => {
				// An empty native result is authoritative: after undo, the editor may
				// still paint the old handles while its selection cache is cleared.
				// Only fall back to the socket when the native request itself failed.
				return text === null ? this.requestSelectionViaSocket(current) : text;
			});
		}
		return this.requestSelectionViaSocket(current);
	}

	private isSpreadsheetDocument(): boolean {
		try {
			const nativeType = (window as any).MobileNativeDocumentType;
			const mapType = (window as any).app?.map?.getDocType?.();
			return nativeType === 'spreadsheet' || mapType === 'spreadsheet';
		} catch (_error) {
			return false;
		}
	}

	extractFullText(): Promise<string> {
		return MobileAiDocumentExtractor.extractFullText();
	}

	private requestSelectionViaNative(preserveWhitespace = false): Promise<string | null> {
		return new Promise((resolve) => {
			const requestId = NativeBridge.createId('selection');
			const documentSessionId = this.nativeBridge.getDocumentSessionId();
			let settled = false;
			const timer = window.setTimeout(() => finish(null), 1500);
			const finish = (text: string | null): void => {
				if (settled) {
					return;
				}
				settled = true;
				window.clearTimeout(timer);
				unsubscribe();
				resolve(text === null ? null : preserveWhitespace ? text : text.trim());
			};
			const unsubscribe = this.nativeBridge.subscribe((message) => {
				if (message.requestId !== requestId) {
					return;
				}
				if (message.type === 'ai.selection.done') {
					const text = message.payload?.text;
					finish(typeof text === 'string' ? text : '');
					return;
				}
				if (
					message.type === 'ai.selection.error' ||
					message.type === 'native.error' ||
					message.type === 'ai.error'
				) {
					finish(null);
				}
			});
			const posted = this.nativeBridge.postMessage({
				protocolVersion: NativeBridge.PROTOCOL_VERSION,
				channel: 'native',
				type: 'ai.selection',
				requestId,
				documentSessionId,
				targetPlatform: 'ios',
				payload: {},
			});
			if (!posted) {
				finish(null);
			}
		});
	}

	private requestSelectionViaSocket(current: string): Promise<string> {
		return new Promise((resolve) => {
			try {
				const appRef = (window as any).app;
				const socket = appRef?.socket;
				if (!socket || typeof socket.sendMessage !== 'function') {
					resolve(current);
					return;
				}
				socket.sendMessage(
					'gettextselection mimetype=text/html,text/plain;charset=utf-8',
				);
				let attempts = 0;
				const poll = (): void => {
					attempts += 1;
					const text = this.getSelectedText().trim();
					if (text && (text !== current || attempts >= 2)) {
						resolve(text);
						return;
					}
					if (attempts >= 10) {
						resolve(text || current);
						return;
					}
					window.setTimeout(poll, 100);
				};
				window.setTimeout(poll, 100);
			} catch (_error) {
				resolve(current);
			}
		});
	}

	private normalizeConversationMessages(
		value: any,
	): MobileAiConversationMessage[] {
		if (!Array.isArray(value)) {
			return [];
		}
		const messages: MobileAiConversationMessage[] = [];
		value.forEach((item) => {
			if (!item || typeof item !== 'object') {
				return;
			}
			const role = item.role === 'assistant' ? 'assistant' : 'user';
			const content =
				typeof item.content === 'string'
					? item.content
					: String(item.content || '');
			messages.push({ role, content });
		});
		return messages;
	}

	private postConversationMessage(
		type: string,
		payload: { [key: string]: any },
	): Promise<{ [key: string]: any }> {
		if (!this.nativeBridge.isAvailable()) {
			return Promise.resolve({});
		}
		const requestId = NativeBridge.createId('conv');
		const documentSessionId = this.nativeBridge.getDocumentSessionId();
		const doneType =
			type === 'ai.conversation.load'
				? 'ai.conversation.loaded'
				: type === 'ai.conversation.save'
					? 'ai.conversation.saved'
					: 'ai.conversation.cleared';
		return new Promise((resolve) => {
			const unsubscribe = this.nativeBridge.subscribe((message) => {
				if (message.requestId !== requestId) {
					return;
				}
				if (message.type === doneType) {
					unsubscribe();
					resolve(message.payload || {});
					return;
				}
				if (message.type === 'ai.error' || message.type === 'native.error') {
					unsubscribe();
					resolve({});
				}
			});
			const posted = this.nativeBridge.postMessage({
				protocolVersion: NativeBridge.PROTOCOL_VERSION,
				channel: 'native',
				type,
				requestId,
				documentSessionId,
				targetPlatform: 'any',
				payload,
			});
			if (!posted) {
				unsubscribe();
				resolve({});
			}
		});
	}

	private emitLocal(message: NativeBridgeEnvelope): void {
		this.listeners.slice().forEach((listener) => listener(message));
	}

	private handleNativeMessage(message: NativeBridgeEnvelope): void {
		if (
			message.targetPlatform &&
			message.targetPlatform !== 'any' &&
			((message.targetPlatform === 'ios' && !(window as any).ThisIsTheiOSApp) ||
				(message.targetPlatform === 'android' &&
					!(window as any).ThisIsTheAndroidApp))
		) {
			return;
		}
		if (message.requestId && message.type.indexOf('ai.') === 0) {
			const expectedSession = this.activeRequests[message.requestId];
			if (
				expectedSession &&
				message.documentSessionId &&
				expectedSession !== message.documentSessionId
			) {
				return;
			}
		}
		this.listeners.slice().forEach((listener) => listener(message));
		if (
			message.requestId &&
			(message.type === 'ai.done' ||
				message.type === 'ai.error' ||
				(message.type === 'ai.state' && message.payload?.state === 'cancelled'))
		) {
			delete this.activeRequests[message.requestId];
		}
	}

	private postLegacy(
		type: string,
		payload: { [key: string]: any },
		requestId: string,
	): boolean {
		if (
			typeof window === 'undefined' ||
			!(window as any).ThisIsTheAndroidApp ||
			typeof (window as any).postMobileMessage !== 'function'
		) {
			delete this.activeRequests[requestId];
			return false;
		}
		try {
			(window as any).postMobileMessage(type + ' ' + JSON.stringify(payload));
			return true;
		} catch (_error) {
			delete this.activeRequests[requestId];
			return false;
		}
	}

	private isAndroid(): boolean {
		return (
			typeof window !== 'undefined' && !!(window as any).ThisIsTheAndroidApp
		);
	}

	private legacyRequestPayload(
		payload: MobileAiRequestPayload,
	): MobileAiRequestPayload {
		if (!this.isAndroid() || typeof payload.taskType !== 'string') {
			return payload;
		}
		const task = WriterAiCatalog.getTask(payload.taskType);
		if (!task || task.androidTaskType === task.taskType) {
			return payload;
		}
		return {
			...payload,
			taskType: task.androidTaskType,
		};
	}
}

if (typeof window !== 'undefined') {
	MobileAiBridge.getInstance();
}
