import {test} from 'node:test'
import assert from 'node:assert/strict'
import {createPlayer,prefersNativeBackgroundPlayback,setPlaybackAudioSession} from '../apps/web/player.js'

const iphone={userAgent:'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)',platform:'iPhone',standalone:true}
test('Native background preference is limited to iOS Home Screen installations',()=>{
  assert.equal(prefersNativeBackgroundPlayback(iphone),true)
  assert.equal(prefersNativeBackgroundPlayback({...iphone,standalone:false},()=>({matches:false})),false)
  assert.equal(prefersNativeBackgroundPlayback({userAgent:'Desktop Linux',standalone:true},()=>({matches:true})),false)
  assert.equal(prefersNativeBackgroundPlayback({userAgent:'Desktop Safari',platform:'MacIntel',maxTouchPoints:5},()=>({matches:true})),true)
  assert.equal(prefersNativeBackgroundPlayback({userAgent:'Desktop Safari',platform:'MacIntel',maxTouchPoints:0},()=>({matches:true})),false)
  assert.doesNotThrow(()=>setPlaybackAudioSession({audioSession:{set type(_) {throw Error('Unsupported')}}}))
  assert.doesNotThrow(()=>setPlaybackAudioSession({}))
})

function fixture(eqEnabled=false) {
  const nodes=new Map(), listeners=new Map(), mediaActions=new Map(), session={type:'auto'}
  const calls=[]
  let src=null, graphAttempts=0
  const elements=id=>{
    if(!nodes.has(id))nodes.set(id,{innerHTML:'',style:{setProperty(){}},classList:{toggle(){}},setAttribute(){},matches(){return false},querySelector(){return {}}})
    return nodes.get(id)
  }
  const media={currentTime:0,readyState:4,paused:true,ended:false,
    get volume(){return 1},set volume(_) {}, // iOS ignores programmatic volume changes
    set src(value){src=value;this.currentTime=0;this.paused=true;this.ended=false},get src(){return src},
    hasAttribute(){return src!==null},removeAttribute(){src=null;this.currentTime=0},
    load(){this.paused=true},async play(){this.paused=false;this.onplay?.();this.onplaying?.()},
    pause(){this.paused=true;this.onpause?.()},
  }
  const saved={mode:'crossfade',fade:6}
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{...iphone,audioSession:session,mediaSession:{setActionHandler:(a,fn)=>mediaActions.set(a,fn)}}})
  globalThis.window={AudioContext:class {constructor(){graphAttempts++;throw Error('Unexpected Web Audio')}},matchMedia:()=>({matches:true})}
  globalThis.document={hidden:false,querySelector:s=>s==='audio'?media:elements(s.slice(1)),getElementById:elements,
    body:elements('body'),addEventListener:(name,fn)=>listeners.set(name,fn),dispatchEvent(){}}
  globalThis.localStorage={getItem:k=>k.startsWith('yam.transitions.')?JSON.stringify(saved):null,setItem(){}}
  const player=createPlayer({tracks:new Map([[1,{id:1,title:'Signal one',duration:30}],[2,{id:2,title:'Signal two',duration:30}]]),state:{},
    api:async(path,method,data)=>{calls.push({path,method,data});return {revision:'r'}},notify(){},changed(){},played:async()=>({play:1}),eq:{enabled:eqEnabled,bands:Array(10).fill(0)},profile:'synthetic'})
  return {player,media,elements,listeners,session,mediaActions,calls,graphAttempts:()=>graphAttempts}
}

test('iOS PWA playback keeps one ordinary media element, ignores forced Web Audio mode and preserves controls',async()=>{
  const h=fixture()
  h.player.init();h.player.bindTransitions()
  assert.equal(h.session.type,'playback')
  assert.equal(h.elements('transition').disabled,true)
  assert.equal(h.elements('volume').disabled,true)
  assert.match(h.elements('transition-note').textContent,/native audio/)
  h.player.start([1,2],0,'playlist:1')
  assert.equal(h.media.src,'/api/stream/1')
  assert.equal(h.media.paused,false)
  h.player.savePolicy('playlist:1',null,1,2,{preset:'smart'})
  h.player.equalizer.setDirectVolume(.25)
  assert.equal(h.graphAttempts(),0)
  h.media.currentTime=15
  document.hidden=true;h.listeners.get('visibilitychange')()
  assert.equal(h.media.paused,false)
  await new Promise(resolve=>setImmediate(resolve))
  assert.ok(h.calls.some(c=>c.path==='me'||c.path==='playback'))
  h.media.ended=true;h.media.paused=true;h.media.onended()
  assert.equal(h.player.current().id,2)
  assert.equal(h.media.src,'/api/stream/2')
  assert.equal(h.media.paused,false)
  h.mediaActions.get('pause')();assert.equal(h.media.paused,true)
  h.mediaActions.get('play')();assert.equal(h.media.paused,false)
  assert.equal(h.graphAttempts(),0)
})

test('iOS PWA enabled EQ uses the existing server EQ stream without a local graph',()=>{
  const h=fixture(true)
  h.player.init();h.player.start([1,2])
  assert.equal(h.media.src,'/api/stream/1?format=mp3&start=0&eq=1')
  h.mediaActions.get('seekto')({seekTime:12})
  assert.equal(h.media.src,'/api/stream/1?format=mp3&start=12&eq=1')
  assert.equal(h.graphAttempts(),0)
})
