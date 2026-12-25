'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');
const { JSDOM } = require('jsdom');

function setup(parts) {
 const dom = new JSDOM('<!doctype html><body></body>');
 const calls = [];
 dom.window.app = { impress: { partList: parts } };
 const controller = { getSelectedText: () => '', insertHyperlink: (text, url) => calls.push({text, url}) };
 const context = vm.createContext({ window: dom.window, document: dom.window.document,
  writerEditorMountSubpageDialog: (_title, content) => {
   dom.window.document.body.appendChild(content);
   return { open() {}, close() {} };
  } });
 const source = fs.readFileSync(require('node:path').join(__dirname, '../src/app/ImpressEditorHyperlinkDialog.ts'), 'utf8');
 vm.runInContext(stripTypeScriptTypes(source) + '\nwindow.Dialog = ImpressEditorHyperlinkDialog;', context);
 const dialog = new dom.window.Dialog(controller);
 dialog.open();
 return { dom, dialog, calls, document: dom.window.document };
}

test('document target uses actual slide names and refuses empty selections', () => {
 const h = setup([{name: '首页'}, {name: '第二页'}, {hash: 'missing'}]);
 try {
  h.document.querySelector('[data-mode="document"]').click();
  const select = h.document.querySelector('[aria-label="目标幻灯片"]');
  assert.deepEqual([...select.options].map(o => o.value), ['', '首页', '第二页']);
  h.document.querySelector('[aria-label="添加超链接"]').click();
  assert.equal(h.calls.length, 0);
  select.value = '第二页';
  h.document.querySelector('[aria-label="文本"]').value = '跳转';
  h.document.querySelector('[aria-label="添加超链接"]').click();
  assert.deepEqual(h.calls, [{text: '跳转', url: '#第二页'}]);
 } finally { h.dom.window.close(); }
});

test('mail target includes encoded subject and body', () => {
 const h = setup([]);
 try {
  h.document.querySelector('[data-mode="mail"]').click();
  h.document.querySelector('[aria-label="收件人"]').value = 'test@example.com';
  h.document.querySelector('[aria-label="主题"]').value = 'A & B';
  h.document.querySelector('[aria-label="正文"]').value = 'hello world';
  h.document.querySelector('[aria-label="添加超链接"]').click();
  assert.deepEqual(h.calls, [{text:'test@example.com', url:'mailto:test@example.com?subject=A%20%26%20B&body=hello%20world'}]);
 } finally { h.dom.window.close(); }
});
