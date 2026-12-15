/* Copyright the Collabora Online contributors. SPDX-License-Identifier: MPL-2.0 */
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

test('native color fallback compares selected RGB runs, not formatting metadata or the end caret', t => {
 const source = fs.readFileSync(path.resolve(__dirname, '../../ios/ios.mm'), 'utf8');
 const body = source.split('} else if (auto *outliner = draw->GetTextEditOutliner()) {')[1]
  .split('\n        }\n        result.shadow')[0];
 assert(body, 'use the actual native fallback source');
 const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'impress-color-ranges-'));
 t.after(() => fs.rmSync(directory, { recursive:true, force:true }));
 const cpp = `
#include <algorithm>
#include <vector>
#include <cassert>
#include <cstdint>
using sal_Int32 = int;
constexpr int EE_CHAR_COLOR = 1, COL_AUTO = -1;
enum class SfxItemState { SET, INVALID };
struct Color { int rgb; bool operator==(int other) const { return rgb == other; } int GetRGBColor() const { return rgb; } };
struct Item { int kind, rgb, metadata; int Which() const { return kind; } Color GetValue() const { return {rgb}; } };
struct Attrs { Item item; bool mixed; SfxItemState GetItemState(int) const { return mixed ? SfxItemState::INVALID : SfxItemState::SET; } Item Get(int) const { return item; } };
struct EECharAttrib { const Item *pAttr; int nStart, nEnd; };
struct Engine {
 std::vector<std::vector<EECharAttrib>> paragraphs;
 int GetTextLen(int p) const { int end=0; for(auto r:paragraphs[p]) end=std::max(end,r.nEnd); return end; }
 void GetCharAttribs(int p, std::vector<EECharAttrib>& runs) const { runs=paragraphs[p]; }
 Attrs GetAttribs(int p,int start,int end) const {
  Item value{EE_CHAR_COLOR,-1,0}; bool found=false, mixed=false;
  for(auto r:paragraphs[p]) if(r.pAttr->Which()==EE_CHAR_COLOR && r.nStart<end && r.nEnd>start) {
   if(found && (value.rgb!=r.pAttr->rgb || value.metadata!=r.pAttr->metadata)) mixed=true;
   value=*r.pAttr; found=true;
  }
  return {value,mixed};
 }
};
struct Position { int nPara,nIndex; };
struct Selection { Position start,end; void Adjust() { if(start.nPara>end.nPara || (start.nPara==end.nPara && start.nIndex>end.nIndex)) std::swap(start,end); } };
struct TextView { Selection selection; Selection GetSelection() { return selection; } };
struct Outliner { Engine engine; const Engine& GetEditEngine() { return engine; } };
int read(Outliner *outliner,TextView *textView) { struct { int color=-2; } result;
${body}
 return result.color;
}
int main() {
 Item purple{1,0x800080,1}, themedPurple{1,0x800080,2}, black{1,0,0}, shadow{2,1,0}, automatic{1,-1,0};
 Outliner out{{{{{&purple,0,4},{&themedPurple,4,9},{&shadow,2,7},{&black,9,9}}}}};
 TextView view{{{0,0},{0,9}}};
 assert(read(&out,&view)==0x800080); // Same RGB, distinct metadata and shadow run.
 view.selection={{0,9},{0,0}}; assert(read(&out,&view)==0x800080);
 out.engine.paragraphs[0].push_back({&black,9,10});
 assert(read(&out,&view)==0x800080); // Unselected end character must not leak in.
 view.selection={{0,0},{0,10}}; assert(read(&out,&view)==-2); // Truly different colors.
 view.selection={{0,9},{0,10}}; assert(read(&out,&view)==0); // Black is a valid color.
 out.engine.paragraphs.push_back({{&themedPurple,0,3}});
 view.selection={{0,0},{1,3}}; assert(read(&out,&view)==-2);
 view.selection={{0,0},{0,9}}; assert(read(&out,&view)==0x800080);
 out.engine.paragraphs={{{&automatic,0,2}}};
 view.selection={{0,0},{0,2}}; assert(read(&out,&view)==-1);
}
`;
 const input = path.join(directory, 'ranges.cpp'), output = path.join(directory, 'ranges');
 fs.writeFileSync(input, cpp);
 const build = spawnSync('xcrun', ['clang++','-std=c++17',input,'-o',output], { encoding:'utf8' });
 assert.equal(build.status,0,build.stderr);
 const run = spawnSync(output,[],{encoding:'utf8'});
 assert.equal(run.status,0,run.stderr);
});
