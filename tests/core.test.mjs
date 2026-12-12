import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { createLoadGate, resumePosition, validateTranscript, placeStem, parsePlaceKey, placeProgress, findAliasPlace, adoptPlace } from '../reader-core.mjs';

test('late completion of an interrupted open cannot replace the latest book',async()=>{
 const gate=createLoadGate();let visible='previous';
 let release;const delayed=new Promise(r=>release=r);
 const first=gate.begin();
 const work=(async()=>{await delayed;if(gate.current(first)) visible='old request';})();
 const second=gate.begin();assert.equal(first.signal.aborted,true);
 gate.check(second);visible='latest request';gate.finish(second);release();await work;
 assert.equal(visible,'latest request');assert.throws(()=>gate.check(first),{name:'AbortError'});
});
test('cancel retains the previous book and allows a new open',()=>{
 const gate=createLoadGate();const cancelled=gate.begin();gate.cancel();
 assert.equal(gate.busy,false);assert.throws(()=>gate.check(cancelled),{name:'AbortError'});
 const next=gate.begin();gate.check(next);assert.equal(gate.finish(cancelled),false);assert.equal(gate.busy,true);assert.equal(gate.finish(next),true);
});
test('new silent reading keeps audio at zero across reload, while restoring the read passage',()=>{
 const saved={positionVersion:2,time:0,narr:0,you:160,far:0};
 assert.deepEqual(resumePosition(saved,200,100,i=>i/2),{time:0,you:160,far:0});
});
test('legacy recovered reading position and nonzero saved audio remain compatible',()=>{
 assert.equal(resumePosition({time:0,narr:0,you:160},200,100,i=>i/2).time,80);
 assert.equal(resumePosition({time:40,narr:80,you:160},200,100,i=>i/2).time,40);
 assert.equal(resumePosition({positionVersion:2,time:40,narr:80,you:160,far:60},200,100,i=>i/2).far,60);
});
test('resume clamps stale positions to replacement book bounds',()=>{
 const resume=resumePosition({positionVersion:2,time:999,you:999,narr:999,far:999},20,10,i=>i/2);
 assert.deepEqual(resume,{time:9.5,you:19,far:10});
});
test('bad transcript schema fails before alignment and actual sample validates',async()=>{
 assert.throws(()=>validateTranscript({words:[{w:'hi',s:2},{w:'there',s:1}]}),/out-of-order/);
 assert.throws(()=>validateTranscript({words:[{w:null,s:0}]}),/invalid/);
 assert.throws(()=>validateTranscript({words:[]}),/nonempty/);
 const sample=JSON.parse(await readFile(new URL('../sample/sample.words.json',import.meta.url),'utf8'));
 assert.equal(validateTranscript(sample),sample);
});

// Run actual UI behavior functions from the inline module against controlled effects.
const html=await readFile(new URL('../index.html',import.meta.url),'utf8');
function actual(name) {
 const start=html.indexOf(`function ${name}(`);assert.ok(start>=0,name);
 const end=html.indexOf('\n}',start);assert.ok(end>=0,name);
 return html.slice(start,end+2);
}
function controls() {
 const effects=[];const elements=new Map();
 const el=id=>elements.get(id) || (elements.set(id,{hidden:false,disabled:false,textContent:'',classList:{add(){},remove(){},toggle(){}},querySelectorAll(){return[]},setAttribute(){}}),elements.get(id));
 const context={S:{loaded:true,mode:'read',audioFiles:['audio'],words:Array.from({length:200},(_,i)=>({p:1,s:'word'+i})),you:0,narr:0,follow:true,marking:false},loadGate:{busy:false},audio:{paused:true},selection:null,markReturn:null,effects,$:el,
 document:{body:{classList:{add(){},remove(){}}},querySelectorAll(){return[]}},aside:{classList:{remove(){}}},getSelection:()=>({toString:()=>''}),
 inFlow:()=>true,sentenceOf:i=>i,sentEl:()=>null,wordEl:()=>null,timeForWord:i=>i/2,wordForTime:t=>t*2,
 scrollToWord:i=>effects.push(['scroll',i]),updateApart:()=>{},save:()=>effects.push(['save']),remember:()=>effects.push(['remember']),
 seekGlobal:t=>effects.push(['seek',t]),play:()=>{effects.push(['play']);context.audio.paused=false;},pause:()=>{effects.push(['pause']);context.audio.paused=true;},
 setMode:m=>{context.S.mode=m;effects.push(['mode',m]);},setFull:()=>{},setTucked:()=>{},rebuildAnchors:()=>{},globalTime:()=>40,toast:()=>{},
 closeSelection:()=>{context.selection=null;el('passage').hidden=true;},esc:s=>s,
 };vm.createContext(context);return context;
}
test('repeated prose taps are silent and preserve the narrator position',()=>{
 const c=controls();vm.runInContext(actual('selectPassage')+'\n'+actual('selectBookText'),c);
 for(const i of [90,20,150])c.selectBookText(i);
 assert.equal(c.S.you,150);assert.equal(c.S.narr,0);assert.equal(c.audio.paused,true);
 assert.equal(c.effects.some(([x])=>x==='seek'||x==='play'),false);assert.equal(c.$('passage').hidden,false);
});
test('explicit Listen from here is the only selection action that seeks and plays',()=>{
 const c=controls();vm.runInContext(actual('listenFrom'),c);c.listenFrom(80,40);
 assert.deepEqual(c.effects.filter(([x])=>x==='seek'||x==='play'),[['seek',40],['play']]);assert.equal(c.S.mode,'both');
});
test('sync repair exposes text, cancel restores Listen and the previous pause state',()=>{
 const c=controls();c.S.mode='listen';c.S.you=70;c.S.narr=80;
 vm.runInContext(actual('startMark')+'\n'+actual('endMark'),c);
 c.startMark();assert.equal(c.S.mode,'both');assert.equal(c.S.marking,true);assert.equal(c.audio.paused,false);
 c.endMark(false);assert.equal(c.S.mode,'listen');assert.equal(c.S.you,70);assert.equal(c.S.marking,false);assert.equal(c.audio.paused,true);
 c.startMark();c.endMark(false);assert.equal(c.S.mode,'listen');assert.equal(c.audio.paused,true);
});
test('search arrow navigation selects a result without seeking, playing or changing reading position',()=>{
 const c=controls();c.hits=[40,80,120];c.sel=-1;c.runPendingSearch=()=>{};c.setSearchTarget=t=>c.searchTarget=t;
 const buttons=c.hits.map(()=>({classList:{toggle(){}},scrollIntoView(){}}));c.$('results').querySelectorAll=()=>buttons;
 vm.runInContext(actual('goHit'),c);c.goHit(0);c.goHit(1);c.goHit(2);
 assert.equal(c.searchTarget.i,120);assert.equal(c.S.you,0);assert.equal(c.audio.paused,true);
 assert.equal(c.effects.some(([x])=>x==='play'||x==='seek'),false);
});
test('switching to Read pauses already-playing audio without changing its seek position',()=>{
 const c=controls();c.audio.paused=false;c.S.mode='both';c.S.pages=[];c.MODES={read:'Read',listen:'Listen',both:'Both'};
 c.book={classList:{add(){},remove(){}}};c.requestAnimationFrame=f=>f();c.localStorage={setItem(){}};
 vm.runInContext(actual('setMode'),c);c.setMode('read');
 assert.equal(c.S.mode,'read');assert.equal(c.audio.paused,true);assert.equal(c.effects.some(([x])=>x==='seek'),false);
});
test('overlapping local imports preserve both cache entries and only the current last book',async()=>{
 const firstDoc={},secondDoc={},writes=[];let releaseFirst;
 const blocked=new Promise(r=>releaseFirst=r);
 const c=controls();c.cacheWrite=Promise.resolve();c.localBooks=[];c.S.pdfDoc=firstDoc;c.renderShelf=()=>{};
 c.idb={set:async(key,value)=>{if(key==='book:first')await blocked;writes.push([key,structuredClone(value)]);return true;}};
 vm.runInContext(actual('cacheOpenedBook'),c);
 const first=c.cacheOpenedBook({item:{key:'first',title:'First'},files:{pdf:'first.pdf'},served:null,pdfDoc:firstDoc});
 c.S.pdfDoc=secondDoc;
 const second=c.cacheOpenedBook({item:{key:'second',title:'Second'},files:{pdf:'second.pdf'},served:null,pdfDoc:secondDoc});
 releaseFirst();await first;await second;
 assert.deepEqual(Array.from(c.localBooks,b=>b.key),['second','first']);
 assert.deepEqual(writes.filter(([key])=>key==='last').map(([,value])=>value.pdf),['second.pdf']);
 assert.deepEqual(writes.filter(([key])=>key==='library').at(-1)[1].map(b=>b.key),['second','first']);
});

// ---- a place follows the PDF when its file name changes (random Blob suffix on re-hosting)
const OLD='rl:reality-is-broken-book-me2cppx2VRt1Drz7UUCCEAYWVTFFYf.pdf:1613057';
const REHOSTED='rl:reality-is-broken-book-2vVLlbesCZT0h0eIBWIyNKF2LAo4Y8.pdf:1613057';
const LOCAL='rl:reality-is-broken-book.pdf:1613057';
// The three Reality Is Broken entries recovered from the browser, as they were saved.
const recovered=[
 [OLD,{narr:60000,you:32995,time:23346.88,manual:[],speed:2,recent:[],far:23346.88,farSeen:0}],
 [REHOSTED,{positionVersion:2,narr:989,you:0,time:0.1232547717546062,manual:[],speed:2,recent:[],far:0.1232547717546062,farSeen:0,page:1,audioPage:8}],
];
test('the random hosting suffix is ignored, ordinary long names are not',()=>{
 assert.equal(placeStem('reality-is-broken-book-me2cppx2VRt1Drz7UUCCEAYWVTFFYf.pdf'),'reality-is-broken-book');
 assert.equal(placeStem('reality-is-broken-book.pdf'),'reality-is-broken-book');
 assert.equal(placeStem('internationalization-and-localisation.pdf'),'internationalization-and-localisation');
 assert.equal(placeStem('Supercalifragilisticexpialidocious.pdf'),'supercalifragilisticexpialidocious');
 assert.deepEqual(parsePlaceKey(OLD),{name:'reality-is-broken-book-me2cppx2VRt1Drz7UUCCEAYWVTFFYf.pdf',size:1613057});
 assert.equal(parsePlaceKey('rl:last'),null);assert.equal(parsePlaceKey('rl:speed'),null);
});
test('a renamed PDF finds the furthest earlier place; other books and sizes are left alone',()=>{
 const other=['rl:art-of-gathering-book.pdf:3139386',{time:9000}];
 const sameNameOtherPdf=['rl:reality-is-broken-book-zzzzzzzzzzzzzzzzzzzzzzZ9.pdf:999',{time:50000}];
 const alias=findAliasPlace([...recovered,other,sameNameOtherPdf],LOCAL);
 assert.equal(alias.key,OLD);assert.equal(alias.progress,23346.88);
 assert.equal(findAliasPlace(recovered,OLD)?.key,REHOSTED,'never matches itself');
 assert.equal(findAliasPlace([other],LOCAL),null);
});
test('an unstarted book adopts the old place, keeping speed and never touching the old key',()=>{
 const alias=findAliasPlace(recovered,LOCAL);
 const placed=adoptPlace({positionVersion:2,time:0,far:0},alias);
 assert.equal(placed.adopted,true);assert.equal(placed.from,OLD);
 assert.equal(placed.state.time,23346.88);assert.equal(placed.state.far,23346.88);assert.equal(placed.state.positionVersion,2);
 assert.equal(placed.state.speed,2);
 assert.equal('narr' in placed.state||'you' in placed.state,false,'word numbers from another transcript are not carried over');
 assert.equal(recovered[0][1].time,23346.88);
});
test('real progress under the current name is kept; the earlier place is only offered as furthest',()=>{
 const own={positionVersion:2,time:600,far:600,narr:10,you:10};
 const placed=adoptPlace(own,findAliasPlace(recovered,LOCAL));
 assert.equal(placed.adopted,false);assert.equal(placed.state.time,600);assert.equal(placed.state.you,10);
 assert.equal(placed.state.far,23346.88);
 assert.equal(adoptPlace(own,null).state,own);
 assert.equal(adoptPlace({time:90000},findAliasPlace(recovered,LOCAL)).adopted,false,'a further own place is not replaced');
});
test('a shelf place seeds a browser that never held the book, and loses to a further saved place',()=>{
 const seed={time:23346.88,note:'recovered'};
 const a=findAliasPlace([],LOCAL,seed);assert.equal(a.seed,true);assert.equal(adoptPlace({},a).state.time,23346.88);
 assert.equal(findAliasPlace([[OLD,{time:30000,far:30000}]],LOCAL,seed).key,OLD);
 assert.equal(placeProgress(null),0);assert.equal(placeProgress({time:NaN,far:5}),5);
});
test('shelf label shows the earlier place for a book saved under a new file name',()=>{
 const html2=html;const start=html2.indexOf('function progressLabel(');const end=html2.indexOf('\n}',start)+2;
 const store=new Map([[REHOSTED,JSON.stringify(recovered[1][1])],[OLD,JSON.stringify(recovered[0][1])]]);
 const c={stored:k=>{try{return JSON.parse(store.get(k))??{}}catch{return {}}},placeProgress,findAliasPlace,UNSTARTED_SECONDS:30,
  savedPlaces:()=>[...store].map(([k,v])=>[k,JSON.parse(v)]),fmt:t=>{t=Math.max(0,t|0);const h=t/3600|0,m=(t%3600)/60|0,s=t%60;return (h?h+':'+String(m).padStart(2,'0'):m)+':'+String(s).padStart(2,'0')}};
 vm.createContext(c);vm.runInContext(html2.slice(start,end),c);
 assert.match(c.progressLabel(REHOSTED,true),/Continue · 6:29:06|Continue · 6:29:07/);
 assert.equal(c.progressLabel(undefined,false,{time:23346.88}).startsWith('6:29:0'),true);
});
