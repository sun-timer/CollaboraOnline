/* Copyright the Collabora Online contributors. SPDX-License-Identifier: MPL-2.0 */
'use strict';
const test = require('node:test'), assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const ts = require('typescript'), {JSDOM} = require('jsdom');
const read = name => fs.readFileSync(path.join(__dirname, '../src', name), 'utf8');
function idleFixture(connected = true, silent = false) {
 const dom = new JSDOM('<body></body>'), {window} = dom, document = window.document;
 const messages = [], removed = [], closed = []; let loaded = 0;
 const app = {console:{debug(){}}, setCursorVisibility:v=>messages.push(v), socket:{connected:()=>connected,sendMessage:m=>messages.push(m)},
  LOUtil:{onRemoveHTMLElement:(_node,callback)=>removed.push(callback)},layoutingService:{appendLayoutingTask:fn=>fn()}};
 const map = {_docLoaded:true,_textInput:{hideCursor(){}},fire:(type,event)=>messages.push([type,event]),loadDocument:()=>loaded++,
  _docLayer:{isCalc:()=>false,allowDrawing:()=>messages.push('drawing')},uiManager:{generateModalId:id=>'modal-'+id,closeDialog:id=>closed.push(id),
   showInfoModal(id){for(const name of ['modal-'+id,'modal-'+id+'-overlay',id]){const el=document.createElement('div');el.id=name;document.body.append(el)}},closeModal:id=>closed.push(id)}};
 map.jsdialog={closeDialog:id=>closed.push(id)};
 const timers = new Map(); let timerId=0;
 const context={window,document,app,Date,TileManager:{clearPreFetch(){}},setTimeout:fn=>(timers.set(++timerId,fn),timerId),clearTimeout:id=>timers.delete(id),_:x=>x};
 window.app=app;window.L={Browser:{cypressTest:false}};window.mode={isDesktop:()=>false};window.idleTimeoutSecs=60;
 vm.runInNewContext(ts.transpileModule(read('control/Control.IdleHandler.ts'),{compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText,context);
 const idle=app.idleHandler;idle.map=map;if(silent) idle.getIdleMessage=()=>'';
 return {idle,window,document,messages,removed,closed,loaded:()=>loaded};
}
for(const silent of [false,true]) test('idle modal resumes on touch, including silent mode '+silent,()=>{
 const f=idleFixture(true,silent);f.idle._dim();assert.equal(f.idle._active,false);
 const overlay=f.document.getElementById('modal-inactive_user_message-overlay');
 overlay.dispatchEvent(new f.window.Event('touchstart'));
 overlay.dispatchEvent(new f.window.Event('pointerdown'));
 f.removed.forEach(fn=>fn());
 assert.equal(f.idle._active,true);assert.equal(f.messages.filter(m=>m==='useractive').length,1);
 assert.ok(f.closed.includes('modal-inactive_user_message'));assert.ok(f.messages.includes('drawing'));
});
test('disconnected idle session uses existing load path instead of pretending to be active',()=>{
 const f=idleFixture(false);f.idle._dim();f.document.getElementById('modal-inactive_user_message-overlay').dispatchEvent(new f.window.Event('touchstart'));
 assert.equal(f.loaded(),1);assert.equal(f.idle._active,false);
});
function inputFixture() {
 const dom=new JSDOM('<body></body>'), {window}=dom;
 window.L={Layer:{extend:spec=>spec},textInput(){}};
 window.ThisIsTheiOSApp=true;window.mode={isChromebook:()=>false};window.keyboard={guessOnscreenKeyboard:()=>true};
 vm.runInNewContext(read('layer/marker/TextInput.js'),{window,document:window.document,navigator:{platform:'iPhone'},app:{},console});
 const calls=[];const input=Object.create(window.L.TextInput);Object.assign(input,{_map:{isEditMode:()=>true},_textArea:{focus:options=>calls.push(options),removeAttribute(){}},_setAcceptInput(){},_iosReadingClipboardLocked:()=>false});
 return {window,input,calls};
}
test('dismissed keyboard and function sheets suppress unsolicited canvas focus',()=>{
 const f=inputFixture();f.window.__coolIOSKeyboardDismissed=true;f.input.focus(true);assert.equal(f.calls.length,0);
 f.window.__coolIOSKeyboardDismissed=false;const sheet=f.window.document.createElement('div');sheet.className='writer-function-sheet';f.window.document.body.append(sheet);
 f.input.focus(true);assert.equal(f.calls.length,0);sheet.remove();f.input.focus(true);assert.equal(f.calls.length,1);assert.equal(f.calls[0].preventScroll,true);
});
function nativeScript(name, end) {
 const source=fs.readFileSync(path.join(__dirname,'../../ios/Mobile/DocumentViewController.mm'),'utf8');
 const start=source.indexOf(name);assert.notEqual(start,-1);
 const fragment=source.slice(start,source.indexOf(end,start));
 return [...fragment.matchAll(/@?"((?:\\.|[^"\\])*)"/g)].map(match=>JSON.parse('"'+match[1]+'"')).join('');
}
test('native chrome tracks full sheets and quick action identity, restoring on removal',async()=>{
 const dom=new JSDOM('<body></body>');const {window}=dom;const sent=[];
 window.webkit={messageHandlers:{editorChrome:{postMessage:state=>sent.push(state)}}};
 vm.runInNewContext(nativeScript('NSString *editorChromeScript =','[userContentController addUserScript'),{window,document:window.document,MutationObserver:window.MutationObserver});
 const sheet=window.document.createElement('div');sheet.className='writer-function-sheet';window.document.body.append(sheet);await Promise.resolve();
 assert.equal(sent.at(-1).panel,true);assert.equal(sent.at(-1).active,'功能');sheet.remove();await Promise.resolve();
 const quick=window.document.createElement('div');quick.className='writer-quick-action-bar';quick.dataset.toolbarEntry='段落';window.document.body.append(quick);await Promise.resolve();
 assert.equal(sent.at(-1).panel,false);assert.equal(sent.at(-1).active,'段落');quick.remove();await Promise.resolve();
 assert.equal(sent.at(-1).active,'');dom.window.close();
});
test('active tab reveal scrolls only its own container instead of moving the canvas',()=>{
 const dom=new JSDOM('<div id="tabs"><button class="writer-function-tab--active"></button></div>');const {window}=dom;
 window.requestAnimationFrame=fn=>fn();const context={window,document:window.document};
 vm.runInNewContext(ts.transpileModule(read('app/WriterEditorSheet.ts')+'\nwindow.Sheet = WriterEditorSheet;', {compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText,context);
 const scroll=window.document.getElementById('tabs');scroll.getBoundingClientRect=()=>({left:0,right:200});scroll.firstElementChild.getBoundingClientRect=()=>({left:230,right:280});
 window.Sheet.revealActiveTab(scroll,20);assert.equal(scroll.scrollLeft,100);dom.window.close();
});
test('native caret visibility does not re-open a dismissed keyboard or focus through a panel',()=>{
 const dom=new JSDOM('<body></body>'),{window}=dom;let callback, focused=0;
 const app={events:{on:(_name,fn)=>callback=fn},map:{isEditMode:()=>true,focus:()=>focused++}};window.app=app;
 const source=fs.readFileSync(path.join(__dirname,'../../ios/Mobile/DocumentViewController.mm'),'utf8');
 const method=source.indexOf('- (void)installCaretKeyboardHookIntoWebView\n{');assert.notEqual(method,-1);
 const fragment=source.slice(method,source.indexOf('})();"];',method)+8);
 const script=[...fragment.matchAll(/@?"((?:\\.|[^"\\])*)"/g)].map(match=>JSON.parse('"'+match[1]+'"')).join('');
 vm.runInNewContext(script,{window,document:window.document,app});
 window.__coolIOSKeyboardDismissed=true;callback({detail:{visible:true}});assert.equal(focused,0);
 callback({detail:{visible:false}});window.__coolIOSKeyboardDismissed=false;
 const sheet=window.document.createElement('div');sheet.className='writer-function-sheet';window.document.body.append(sheet);
 callback({detail:{visible:true}});assert.equal(focused,0);callback({detail:{visible:false}});sheet.remove();
 callback({detail:{visible:true}});assert.equal(focused,1);dom.window.close();
});
test('opening an iOS function sheet resigns the actual input and focuses non-editable panel chrome',()=>{
 const dom=new JSDOM('<body><textarea id="input"></textarea></body>'),{window}=dom;const document=window.document;
 const input=document.getElementById('input');input.focus();let logicalBlur=0,nativeBlur=0;
 const blur=input.blur.bind(input);input.blur=()=>{nativeBlur++;blur()};
 window.ThisIsTheiOSApp=true;window.app={map:{_textInput:{blur:()=>logicalBlur++,_textArea:input}}};
 const context={window,document,WriterEditorIcons:{get:()=>''},MobileDocumentPanelViewport:class{open(){}close(){}}};
 vm.runInNewContext(ts.transpileModule(read('app/WriterEditorSheet.ts')+'\nwindow.Sheet = WriterEditorSheet;', {compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText,context);
 const sheet=new window.Sheet('',undefined,{editMode:true});sheet.open();
 assert.equal(logicalBlur,1);assert.equal(nativeBlur,1);assert.equal(window.__coolIOSKeyboardDismissed,true);
 assert.equal(document.activeElement,sheet.panel);assert.notEqual(document.activeElement,input);sheet.close();dom.window.close();
});
