const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const vm = require('node:vm');

function harness(platform = 'ios') {
  const styles = new Map(),
    classes = new Set();
  class Element extends EventTarget {
    style = { setProperty: (key, value) => styles.set(key, value) };
    classList = {
      add: (key) => classes.add(key),
      contains: (key) => classes.has(key),
      toggle: (key, active) =>
        active ? classes.add(key) : classes.delete(key),
    };
    contains() {
      return false;
    }
    querySelector() {
      return null;
    }
  }
  const root = new Element();
  const window = Object.assign(new EventTarget(), {
    innerWidth: 812,
    innerHeight: 375,
    orientation: 90,
    HTMLElement: Element,
    requestAnimationFrame: (fn) => fn(),
    ThisIsTheiOSApp: platform === 'ios',
    ThisIsTheAndroidApp: platform === 'android',
    visualViewport: Object.assign(new EventTarget(), {
      offsetTop: 0,
      height: 375,
    }),
  });
  const context = vm.createContext({
    window,
    screen: { orientation: { type: 'landscape-primary' } },
    document: { activeElement: null },
    HTMLElement: Element,
    requestAnimationFrame: (fn) => fn(),
  });
  const source = fs.readFileSync(
    path.join(__dirname, '../src/app/MobileAiSheet.ts'),
    'utf8',
  );
  vm.runInContext(
    stripTypeScriptTypes(source) +
      '\nglobalThis.Viewport = MobileDocumentPanelViewport;',
    context,
  );
  const viewport = new context.Viewport(root);
  const emit = (name, detail) => {
    const event = new Event(name);
    if (detail) event.detail = detail;
    window.dispatchEvent(event);
  };
  return { viewport, root, window, styles, classes, emit };
}

test('iOS keyboard uses the tighter native and visual bounds exactly once', () => {
  const h = harness();
  h.viewport.open();
  assert(h.classes.has('mobile-document-panel-viewport--landscape'));
  h.window.visualViewport.height = 170;
  h.window.visualViewport.dispatchEvent(new Event('resize'));
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 150 });
  assert.equal(h.styles.get('--document-panel-height'), '150px');
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 375 });
  assert.equal(h.styles.get('--document-panel-height'), '170px');
  h.window.visualViewport.height = 375;
  h.window.visualViewport.dispatchEvent(new Event('resize'));
  assert.equal(h.styles.get('--document-panel-height'), '375px');
});

test('landscape iOS comments and AI tasks keep their height and track only the covered area', () => {
  for (const kind of ['writer-function-sheet', 'mobile-ai-sheet-root']) {
    const h = harness();
    h.classes.add(kind);
    if (kind === 'writer-function-sheet')
      h.root.querySelector = selector => selector === '.writer-comment-sheet' ? {} : null;
    h.viewport.open();
    h.window.innerHeight = 355; // WebKit subtracts the home indicator while typing.
    h.window.visualViewport.height = 150;
    h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 120 });
    assert.equal(h.styles.get('--document-panel-height'), '375px');
    assert.equal(h.styles.get('--document-panel-overlap'), '255px');
    h.window.innerHeight = 375;
    h.window.visualViewport.height = 375;
    h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 375 });
    assert.equal(h.styles.get('--document-panel-height'), '375px');
    assert.equal(h.styles.get('--document-panel-overlap'), '0px');
    h.viewport.close();
  }
});

test('a tall comment field scrolls inside its subpage and keeps its first line visible', () => {
  const h = harness();
  h.classes.add('writer-function-sheet');
  const input = new h.window.HTMLElement();
  const body = {
    contains: node => node === input,
    getBoundingClientRect: () => ({ top: 55, bottom: 350 }),
    scrollTop: 0,
  };
  input.closest = selector => selector.includes('.writer-function-inline-subpage__body') ? body : null;
  input.getBoundingClientRect = () => ({ top: 135, bottom: 231 });
  h.root.contains = body.contains;
  h.root.querySelector = selector => selector === '.writer-comment-sheet' ? input : null;
  h.viewport.open();
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 120 });
  h.viewport.focus({ target: input });
  assert.equal(body.scrollTop, 72);
  h.viewport.close();
});

test('assistant, search, portrait AI and Android still use the visible viewport', () => {
  for (const kind of ['assistant', 'search', 'portrait', 'android']) {
    const h = harness(kind === 'android' ? 'android' : 'ios');
    h.classes.add(kind === 'search' ? 'writer-find-sheet' : 'mobile-ai-sheet-root');
    if (kind === 'assistant') h.classes.add('mobile-ai-assistant-root');
    if (kind === 'portrait') h.window.orientation = 0;
    h.window.visualViewport.height = 140;
    h.viewport.open();
    assert.equal(h.styles.get('--document-panel-height'), '140px');
    h.viewport.close();
  }
});

test('rotation resets an old keyboard frame and retains the existing panel node', () => {
  const h = harness();
  h.viewport.open();
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 140 });
  h.window.innerWidth = 375;
  h.window.innerHeight = 812;
  h.window.orientation = 0;
  h.window.visualViewport.height = 812;
  h.emit('orientationchange');
  assert(!h.classes.has('mobile-document-panel-viewport--landscape'));
  assert.equal(h.styles.get('--document-panel-height'), '812px');
  h.window.visualViewport.height = 300;
  h.window.visualViewport.dispatchEvent(new Event('resize'));
  assert(!h.classes.has('mobile-document-panel-viewport--landscape'));
  assert.equal(h.styles.get('--document-panel-height'), '300px');
});

test('visible viewport offset and invalid native frames are bounded', () => {
  const h = harness('android');
  h.viewport.open();
  h.window.visualViewport.offsetTop = 20;
  h.window.visualViewport.height = 130;
  h.window.visualViewport.dispatchEvent(new Event('scroll'));
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 0, visibleHeight: -50 });
  assert.equal(h.styles.get('--document-panel-top'), '20px');
  assert.equal(h.styles.get('--document-panel-height'), '130px');
});

test('close removes listeners; reopening has no stale keyboard frame', () => {
  const h = harness();
  h.viewport.open();
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 150 });
  h.viewport.close();
  h.window.visualViewport.height = 200;
  h.window.visualViewport.dispatchEvent(new Event('resize'));
  h.emit('cool-ios-keyboard-frame', { webViewHeight: 375, visibleHeight: 50 });
  assert.equal(h.styles.get('--document-panel-height'), '150px');
  h.viewport.open();
  assert.equal(h.styles.get('--document-panel-height'), '200px');
});

test('desktop and hosted web UI are unchanged', () => {
  const h = harness('web');
  h.viewport.open();
  h.emit('resize');
  assert.equal(h.classes.size, 0);
  assert.equal(h.styles.size, 0);
});

test('function and AI sheets preserve their actual input nodes and values while rotating', t => {
    const { JSDOM } = require('jsdom');
    const dom = new JSDOM('<!doctype html><body></body>', { pretendToBeVisual: true });
    t.after(() => dom.window.close());
    const { window } = dom;
    window.ThisIsTheiOSApp = true;
    window.orientation = 90;
    window.requestAnimationFrame = callback => { callback(); return 0; };
    const context = vm.createContext({ window, document: window.document,
        HTMLElement: window.HTMLElement, WriterEditorIcons: { get: () => '' } });
    for (const file of ['MobileAiSheet.ts', 'WriterEditorSheet.ts']) {
        const source = fs.readFileSync(path.join(__dirname, '../src/app', file), 'utf8');
        vm.runInContext(stripTypeScriptTypes(source), context);
    }
    const sheets = vm.runInContext(`[
        new WriterEditorSheet("功能"),
        new MobileAiSheet({title:"AI"}),
        new MobileAiSheet({title:"task", presentation:"writer"}),
        new MobileAiSheet({title:"translate", presentation:"writer", keyboardAvoidance:true}),
        new MobileAiSheet({title:"assistant",landscapePresentation:"wide"})
    ]`, context);
    for (const sheet of sheets) {
        window.orientation = 90;
        window.__coolDocumentWindowLandscape = true;
        const input = window.document.createElement('textarea');
        input.value = '旋转前未提交的输入';
        sheet.body.appendChild(input);
        sheet.open(); input.focus();
        const originalRoot = sheet.root;
        window.orientation = 0;
        window.__coolDocumentWindowLandscape = false;
        window.dispatchEvent(new window.Event('orientationchange'));
        window.dispatchEvent(new window.CustomEvent('cool-ios-keyboard-frame', {
            detail: { webViewHeight: 768, visibleHeight: 320 },
        }));
        assert.equal(sheet.root, originalRoot);
        assert.equal(sheet.body.querySelector('textarea'), input);
        assert.equal(input.value, '旋转前未提交的输入');
        assert(!sheet.root.classList.contains('mobile-document-panel-viewport--landscape'));
        if (sheet.root.classList.contains('mobile-ai-sheet-root--ios-keyboard')) {
            assert.equal(sheet.root.style.height, '320px');
            window.__coolDocumentWindowLandscape = true;
            window.dispatchEvent(new window.Event('orientationchange'));
            assert.equal(sheet.root.style.height, '');
            assert.equal(sheet.root.style.getPropertyValue('--document-panel-height'), '768px');
        }
        sheet.close();
        assert(!sheet.root.isConnected);
    }
});


test('native window geometry overrides physical device rotation for tablet split windows', () => {
    const h = harness();
    h.window.__coolDocumentWindowLandscape = false;
    h.viewport.open();
    assert(!h.classes.has('mobile-document-panel-viewport--landscape'));
    h.window.visualViewport.height = 120;
    h.window.visualViewport.dispatchEvent(new Event('resize'));
    assert(!h.classes.has('mobile-document-panel-viewport--landscape'));
    h.window.__coolDocumentWindowLandscape = true;
    h.emit('resize');
    assert(h.classes.has('mobile-document-panel-viewport--landscape'));
});
