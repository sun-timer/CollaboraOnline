const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.resolve(__dirname, '../../ios/Mobile/DocumentViewController.mm'), 'utf8');
const part = source.split('NSString *assistantChromeScript =')[1].split('[userContentController addUserScript:')[0];
const script = [...part.matchAll(/@?"((?:\\.|[^"\\])*)"/g)].map(m => JSON.parse('"' + m[1] + '"')).join('');

test('native chrome observer follows the assistant lifecycle and ignores unrelated sheets', async t => {
    const dom = new JSDOM('<!doctype html><body></body>');
    t.after(() => dom.window.close());
    const { window } = dom;
    const messages = [];
    window.webkit = { messageHandlers: { assistantChrome: { postMessage: value => messages.push(value) } } };
    vm.runInNewContext(script, { window, document: window.document, MutationObserver: window.MutationObserver });
    assert.deepEqual(messages, [false]);
    const root = window.document.createElement('div'); root.className = 'mobile-ai-sheet-root';
    window.document.body.append(root);
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(messages, [false]);
    const marker = window.document.createElement('button'); marker.className = 'mobile-ai-assistant-clear';
    root.append(marker);
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(messages, [false, true]);
    root.append(window.document.createElement('p'));
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(messages, [false, true]);
    root.remove();
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual(messages, [false, true, false]);
});

test('a detached assistant marker does not hide document chrome', async t => {
    const dom = new JSDOM('<!doctype html><body><button class="mobile-ai-assistant-clear"></button></body>');
    t.after(() => dom.window.close());
    const messages = [];
    dom.window.webkit = { messageHandlers: { assistantChrome: { postMessage: value => messages.push(value) } } };
    vm.runInNewContext(script, { window: dom.window, document: dom.window.document, MutationObserver: dom.window.MutationObserver });
    assert.deepEqual(messages, [false]);
});

test('editor chrome toggles keyboard overlay on inline comment and AI task transitions', async t => {
    const dom = new JSDOM('<!doctype html><body></body>');
    t.after(() => dom.window.close());
    const { window } = dom;
    const { document, MutationObserver } = window;
    const messages = [];
    window.webkit = { messageHandlers: { editorChrome: { postMessage: state => messages.push(state.overlayKeyboard) } } };
    const editor = source.split('NSString *editorChromeScript =')[1].split('[userContentController addUserScript:')[0];
    const code = [...editor.matchAll(/@?"((?:\\.|[^"\\])*)"/g)].map(m => JSON.parse('"' + m[1] + '"')).join('');
    vm.runInNewContext(code, { window, document, MutationObserver });
    const tick = () => new Promise(resolve => setImmediate(resolve));
    document.body.innerHTML = '<div class="writer-function-sheet"></div>';
    await tick();
    const sheet = document.body.firstElementChild;
    sheet.innerHTML = '<div class="writer-comment-sheet"></div>';
    await tick();
    sheet.replaceChildren();
    await tick();
    document.body.innerHTML = '<div class="mobile-ai-sheet-root"></div>';
    await tick();
    document.body.innerHTML = '<div class="mobile-ai-sheet-root mobile-ai-assistant-root"></div>';
    await tick();
    document.body.innerHTML = '<div class="writer-find-sheet"></div>';
    await tick();
    assert.deepEqual(messages, [false, false, true, false, true, false]);
});
