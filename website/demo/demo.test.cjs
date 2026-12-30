'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const test=require('node:test');
const html=fs.readFileSync(path.join(__dirname,'index.html'),'utf8');
const script=html.match(/<script>([\s\S]*?)<\/script>/)[1];
const plain=() => {const ctx={};vm.runInNewContext(script,ctx);return ctx.YamDemoModel;};
function browserFixture(){
  class El{
    constructor(id){this.id=id;this.innerHTML='';this.textContent='';this.value='';this.attrs={};this.events={};this.hidden=false;}
    setAttribute(k,v){this.attrs[k]=String(v);}
    addEventListener(name,fn){this.events[name]=fn;}
    querySelector(){return new El('child');}
    insertAdjacentHTML(where,markup){this.innerHTML=(where==='afterbegin'?markup+this.innerHTML:this.innerHTML+markup);}
    focus(){}
    getClientRects(){return [1];}
  }
  const elements=new Map(), get=id=>{if(!elements.has(id))elements.set(id,new El(id));return elements.get(id);};
  const events={},ticks=[];
  const document={querySelector:q=>get(q.slice(1)),getElementById:get,querySelectorAll:()=>[],addEventListener:(name,fn)=>events[name]=fn};
  const forbidden=()=>{throw Error('Network/storage API must not be used by demo');};
  vm.runInNewContext(script,{document,window:{scrollTo(){}},setTimeout(){return 1;},clearTimeout(){},setInterval(fn){ticks.push(fn);return 1;},fetch:forbidden,XMLHttpRequest:forbidden,localStorage:{getItem:forbidden,setItem:forbidden}});
  const click=(action,props={})=>events.click({target:{closest:()=>({dataset:{action,...props}})}});
  return {get,click,ticks};
}
test('demo has no external assets, media, network or credentials',()=>{
  assert.match(html,/connect-src 'none'/);
  assert.match(html,/media-src 'none'/);
  assert.match(html,/All songs, artists, artwork and listening statistics are fictional/);
  assert.doesNotMatch(html,/<(?:audio|video|iframe|form)\b/i);
  assert.doesNotMatch(html,/<(?:script|link|img)[^>]+(?:src|href)\s*=/i);
  const links=[...html.matchAll(/<a\b[^>]*href="([^"]+)"[^>]*>/g)];
  assert.deepEqual(links.map(m=>m[1]),['https://github.com/Noelka1234/yam#quick-start','https://github.com/Noelka1234/yam/issues/17']);
  for(const [tag] of links) assert.match(tag,/rel="noopener noreferrer"/);
});
test('local catalogue and mood/discovery ranking change coherently',()=>{
  const m=plain(),s=m.makeState();
  assert.equal(m.tracks.length,16);
  s.mood='Chill';s.discovery='More familiar';
  const familiar=m.recommend(s).slice(0,5).map(id=>m.tracks[id]);
  s.discovery='Discover more';
  const newSongs=m.recommend(s).slice(0,5).map(id=>m.tracks[id]);
  assert.ok(newSongs.reduce((sum,t)=>sum+t.plays,0)<familiar.reduce((sum,t)=>sum+t.plays,0));
  s.mood='Workout';s.discovery='Balanced';
  const workout=m.recommend(s)[0];
  s.mood='Chill';
  const chill=m.recommend(s)[0];
  assert.ok(m.tracks[workout].energy>m.tracks[chill].energy);
  assert.match(m.reason(m.tracks[chill],s),/mood|variety/);
});
test('adaptive silent queue never repeats a track and stops cleanly',()=>{
  const m=plain(),s=m.makeState();m.startDJ(s);const ids=[];
  assert.equal(s.queue.length,5);
  for(let i=0;i<20&&s.playing;i++){
    ids.push(m.current(s).id);s.position=m.current(s).duration-1;m.tick(s);
  }
  assert.equal(ids.length,16);
  assert.equal(new Set(ids).size,16);
  assert.equal(s.playing,false);
  assert.equal(s.queue.length,16);
});
test('queue edits and manual player preserve cursor and order',()=>{
  const m=plain(),s=m.makeState();
  assert.equal(m.addQueue(s,15),true);
  assert.equal(m.addQueue(s,15),false);
  assert.equal(m.removeQueue(s,0),false);
  m.advance(s,1);const now=m.current(s).id;
  assert.equal(m.removeQueue(s,0),true);
  assert.equal(m.current(s).id,now);
  s.position=50;m.advance(s,-1);
  assert.equal(s.position,0);
  assert.equal(m.current(s).id,now);
});
test('filter and replay use sample facts and consistent totals',()=>{
  const m=plain(),s=m.makeState();s.search='north atlas';assert.equal(m.filtered(s).length,2);
  s.search='';s.filter='liked';assert.equal(m.filtered(s).length,3);
  for(const period of ['week','month']){s.period=period;const r=m.setDate(s);assert.equal(r.days.reduce((a,b)=>a+b),r.plays);assert.equal(r.genres.reduce((a,entry)=>a+entry[1],0),100);assert.equal(r.counts.reduce((a,b)=>a+b),r.plays);assert.equal(r.counts.filter(n=>n>0).length,r.differentTracks);assert.equal(new Set(m.tracks.filter((_,i)=>r.counts[i]>0).map(t=>t.artist)).size,r.artists);assert.ok(r.activeDays<= (period==='week'?7:30));}
});
test('actual embedded click handlers render the demo views, queue and reset',()=>{
  const {get,click,ticks}=browserFixture();
  assert.match(get('view').innerHTML,/Your daily mixes/);
  assert.doesNotMatch(get('view').innerHTML,/Yam DJ|data-action="start-dj"/);
  assert.match(get('desktop-nav').innerHTML,/data-page="mixes"/);
  assert.match(get('mobile-nav').innerHTML,/data-page="mixes"/);
  click('nav',{page:'library'});
  assert.match(get('view').innerHTML,/16 of 16 tracks/);
  get('search').events.input({target:{value:'north atlas'}});
  assert.match(get('view').innerHTML,/2 of 16 tracks/);
  click('like',{id:'1'});assert.match(get('view').innerHTML,/Unlike Blue Hour/);
  click('track',{id:'1'});assert.match(get('now').innerHTML,/Blue Hour/);
  click('add',{id:'15'});click('queue');assert.match(get('queue-panel').innerHTML,/Late Train/);
  assert.equal(get('queue-panel').hidden,false);
  click('queue');assert.equal(get('queue-panel').hidden,true);
  click('nav',{page:'mixes'});
  assert.match(get('view').innerHTML,/<h1>Mixes<\/h1><h2>Yam DJ<\/h2>/);
  assert.match(get('view').innerHTML,/Daily mixes/);
  click('mood',{mood:'Workout'});
  assert.match(get('view').innerHTML,/data-mood="Workout" aria-pressed="true"/);
  click('discovery',{discovery:'Discover more'});
  assert.match(get('view').innerHTML,/data-discovery="Discover more" aria-pressed="true"/);
  click('start-dj');assert.match(get('controls').innerHTML,/Pause simulation/);
  assert.equal(get('seek').value,0);ticks[0]();assert.equal(get('seek').value,1);
  const active=get('now').innerHTML;
  click('nav',{page:'home'});
  assert.doesNotMatch(get('view').innerHTML,/Yam DJ|data-action="start-dj"/);
  assert.equal(get('now').innerHTML,active);
  assert.match(get('controls').innerHTML,/Pause simulation/);
  click('nav',{page:'mixes'});
  assert.match(get('view').innerHTML,/Start new DJ mix/);
  click('next');assert.equal(get('seek').value,0);
  click('nav',{page:'replay'});assert.match(get('view').innerHTML,/Recorded plays<\/small><strong>76<\/strong>/);
  assert.match(get('view').innerHTML,/Active days<\/small><strong>7<\/strong>/);
  click('period',{period:'month'});assert.match(get('view').innerHTML,/Recorded plays<\/small><strong>298<\/strong>/);
  assert.match(get('view').innerHTML,/Active days<\/small><strong>26<\/strong>/);
  assert.doesNotMatch(get('view').innerHTML,/Listening time/);
  click('reset');assert.match(get('view').innerHTML,/Your daily mixes/);
  assert.match(get('controls').innerHTML,/Start simulation/);
});

test('transition examples compare two joins without modifying playback',()=>{
  const {get,click,ticks}=browserFixture();
  const home=get('view').innerHTML;
  assert.match(home,/daily mixes/);
  assert.match(home,/Offline listening/);
  assert.match(home,/included in beta 2/);
  assert.match(home,/data-mode="Auto" aria-pressed="true"/);
  assert.match(home,/2.5 s overlap/);
  click('mix',{id:'0'});
  ticks[0]();
  const now=get('now').innerHTML, before=get('seek').value;
  for(const [mode,expected] of [['Off',['No overlap','No overlap']],['Fade',['4 s overlap','4 s overlap']],['Auto',['2.5 s overlap','1 s overlap']]]){
    click('compare',{mode});
    const results=[...get('join-chart').innerHTML.matchAll(/<b>(.*?)<\/b>/g)].map(m=>m[1]);
    assert.deepEqual(results,expected);
    assert.equal(get('now').innerHTML,now);
    assert.equal(get('seek').value,before);
  }
  click('compare',{mode:'Off'});
  click('next');
  assert.match(get('view').innerHTML,/data-mode="Off" aria-pressed="true"/);
  assert.match(get('now').innerHTML,/Blue Hour/);
  click('reset');
  assert.match(get('view').innerHTML,/data-mode="Auto" aria-pressed="true"/);
});
