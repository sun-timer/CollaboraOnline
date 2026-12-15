const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const ts = require('typescript');
const {JSDOM} = require('jsdom');
function load(context, file, exportName) {
 const source=fs.readFileSync(path.join(__dirname,'../src',file),'utf8');
 vm.runInContext(ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.None}}).outputText+(exportName?`;globalThis.${exportName}=${exportName};`:''),context);
}
function batch() {
 const dom=new JSDOM('<body/>');let session='one',text='hello, world',pasteResult=true,reads=0,pastes=[];
 const context=vm.createContext({window:dom.window,document:dom.window.document,
  MobileAiSheet:class {constructor(options){this.options=options;} setBody(body){this.body=body;}open(){}close(){this.options.onClose?.();}},
  MobileAiBridge:{getInstance:()=>({getSelectedTextAsync:async(preserve)=>{assert.equal(preserve,true);reads++;return text;}})},
  NativeBridge:{getInstance:()=>({getDocumentSessionId:()=>session})}});
 dom.window.app={map:{_clip:{pastePlainText:value=>{pastes.push(value);return pasteResult;}}}};
 load(context,'app/FormatBatchProcessor.ts','FormatBatchProcessor');load(context,'app/MobileAiFormatBatchDialog.ts','MobileAiFormatBatchDialog');
 const dialog=new context.MobileAiFormatBatchDialog();dialog.open();dialog.rules[0]=true;
 return {dialog,pastes,context,setText:v=>text=v,setPaste:v=>pasteResult=v,setSession:v=>session=v,reads:()=>reads,close:()=>dom.window.close()};
}
test('format batch reports empty selections and failed writes without success feedback',async()=>{
 const h=batch();try{h.setText('');await h.dialog.apply();assert.match(h.dialog.status.textContent,/请先选择/);assert.equal(h.pastes.length,0);
 h.setText('hello, world');h.setPaste(false);await h.dialog.apply();assert.match(h.dialog.status.textContent,/无法写入/);assert.equal(h.dialog.applyButton.disabled,false);
 }finally{h.close();}
});
test('format batch prevents duplicate submission and preserves whitespace',async()=>{
 const h=batch();try{h.setText(' hello, world ');const first=h.dialog.apply();await h.dialog.apply();await first;
 assert.equal(h.reads(),1);assert.deepEqual(h.pastes,[' hello， world ']);assert.match(h.dialog.status.textContent,/已提交/);
 }finally{h.close();}
});
test('closing or switching document during selection read prevents batch paste',async()=>{
 for(const action of ['close','switch']) {const h=batch();try{const pending=h.dialog.apply();if(action==='close')h.dialog.sheet.close();else h.setSession('two');await pending;assert.equal(h.pastes.length,0);}finally{h.close();}}
});
test('iOS blank presentation paints page independently of slide objects; Android keeps existing path',()=>{
 const fills=[];const app={file:{fileBasedView:false},activeDocument:{fileSize:{pX:960,pY:540}}};
 const context=vm.createContext({window:{ThisIsTheiOSApp:true},app,CanvasSectionObject:class{}});
 load(context,'canvas/sections/TilesSection.ts');const section=Object.create(context.cool.TilesSection.prototype);
 section.map={getDocType:()=> 'presentation',_docLayer:{_docType:'presentation'}};
 section.containerObject={getDocumentAnchorSection:()=>({}),getDocumentBackgroundColor:()=> '#fff'};
 section.context={save(){},restore(){},fillRect:(...args)=>fills.push(args)};
 section.drawPageBackgrounds({viewBounds:{min:{x:10,y:20}}});assert.deepEqual(fills,[[-10,-20,960,540]]);
 context.window.ThisIsTheiOSApp=false;section.drawPageBackgrounds({});assert.equal(fills.length,1);
});
test('iOS presentation resizes without an SVG and Android does not enter the fallback',()=>{
 const app={definitions:{},map:{getDocType:()=> 'presentation'}};
 const context=vm.createContext({window:{ThisIsTheiOSApp:true},app,CanvasSectionObject:class{}});
 load(context,'canvas/sections/ShapeHandlesSection.ts');const shape=Object.create(app.definitions.shapeHandlesSection.prototype);
 let moves=0,redraws=0;shape.sectionProperties={};shape.containerObject={isDraggingSomething:()=>true,requestReDraw:()=>redraws++};shape.checkHelperLinesAndSnapPoints=()=>{};
 const handle={position:[0,0],stopPropagating(){},moveHandlesOnDrag(){moves++;}};
 assert.equal(shape.moveIOSCalcHandleWithoutSVG(handle,{}, {stopPropagation(){}}),true);assert.equal(moves,1);assert.equal(redraws,1);
 context.window.ThisIsTheiOSApp=false;assert.equal(shape.moveIOSCalcHandleWithoutSVG(handle,{},{}),false);
});
