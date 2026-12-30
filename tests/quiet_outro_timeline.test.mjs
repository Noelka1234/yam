import { test } from 'node:test'
import assert from 'node:assert/strict'
import {createTimeline} from '../apps/web/timeline.js'
import {smartSetting, verifiedSilentOutro} from '../apps/web/smart-transition.js'

const rate=48000, partSize=16*rate
const signal = (length, silenceAt=length, faint=false) => {
  const left=new Float32Array(length), right=new Float32Array(length)
  left.fill(.25,0,silenceAt);right.fill(.25,0,silenceAt)
  if(faint)right[length-1]=.00001
  return {sampleRate:rate,length,numberOfChannels:2,getChannelData:i=>i?right:left}
}
const wait = async fn => {
  for(let i=0;i<100;i++){
    const result=fn();if(result)return result
    await new Promise(resolve=>setTimeout(resolve,10))
  }
  throw Error('Timed-out waiting for scheduler')
}
function harness({gapless=true,faint=false,late=false}={}) {
  const first=signal(partSize + rate/4,13*rate), last=signal(5*rate,0,faint), incoming=signal(12*rate)
  // Prime the real detector; no fake clock for PCM verification.
  for (let i=0;i<12;i++){
    if(verifiedSilentOutro([{buffer:first,offset:0,length:partSize},{buffer:last,offset:rate,length:4*rate}],rate))break
  }
  const previousFetch=globalThis.fetch, previousMatch=globalThis.matchMedia
  const starts=[], ramps=[]
  let releaseIncoming
  const waiting=new Promise(resolve=>{releaseIncoming=resolve})
  globalThis.matchMedia=()=>({matches:false})
  globalThis.fetch=async input=>{
    const url=new URL(input,'https://yam.test'),id=url.pathname.split('/').at(-1),part=Number(url.searchParams.get('part'))
    const buffer=id==='1'?(part===0?first:last):incoming
    if(id==='2'&&late)await waiting
    return {ok:true,headers:new Map([['X-Yam-Frames',String(buffer.length)],['X-Yam-Lead',String(id==='1'&&part===1?rate:0)],['X-Yam-Window',String(partSize)]]),arrayBuffer:async()=>buffer}
  }
  const param = () => ({setValueAtTime:(v,t)=>ramps.push(['set',v,t]),linearRampToValueAtTime:(v,t)=>ramps.push(['ramp',v,t]),cancelScheduledValues:t=>ramps.push(['cancel',t]),setTargetAtTime:()=>{}})
  const context={sampleRate:rate,currentTime:0,state:'running',createGain:()=>({gain:param(),connect(){},disconnect(){}}),createBufferSource:()=>({connect(){},disconnect(){},stop(){},start(at,offset,duration){starts.push({at,offset,duration,buffer:this.buffer})}}),decodeAudioData:async value=>value}
  const tracks=new Map([[1,{id:1,duration:20,format:'wav'}],[2,{id:2,duration:12,format:'wav'}]])
  const timeline=createTimeline({context,input:{},tracks,next:()=>({id:2,index:1}),advance:()=>()=>{},ended:()=>{},started:()=>{},tick:()=>{},fallback:()=>assert.fail('Unexpected fallback'),profile:'synthetic',trimQuietOutro:()=>gapless})
  return {timeline,context,first,last,incoming,starts,ramps,releaseIncoming,cleanup(){timeline.stop();globalThis.fetch=previousFetch;globalThis.matchMedia=previousMatch}}
}
async function advanceFirst(h,setting){
  h.timeline.start(1,0,false,setting)
  await wait(()=>h.starts.length===1)
  h.context.currentTime=3
  await wait(()=>h.starts.length>=2)
}

test('Actual browser scheduler joins across a confirmed silent suffix and restores EOF when replanned',async()=>{
  const h=harness()
  try {
    await advanceFirst(h,smartSetting())
    await wait(()=>h.starts.length===3)
    const [a,b,c]=h.starts
    assert.equal(a.duration+b.duration,20)
    assert.ok(Math.abs(a.at+a.duration-b.at)<.001)
    // Last unsafe sample is at 13s; retain .5s and blend for one second.
    assert.ok(Math.abs(c.at-(a.at+12.5))<.001,JSON.stringify(h.starts.map(({at,duration})=>({at,duration}))))
    assert.ok(h.ramps.some(([kind,v,t])=>kind==='ramp'&&v===0&&Math.abs(t-(a.at+13.5))<.001))
    h.timeline.replan(4)
    await wait(()=>h.starts.length===4)
    assert.ok(Math.abs(h.starts[3].at-(a.at+16))<.001)
  }finally{h.cleanup()}
})

test('No trim for fixed Fade, plain Auto, any faint nonzero channel or late successor',async()=>{
  for(const [options,setting] of [[{},4],[{gapless:false},smartSetting()],[{faint:true},smartSetting()],[{late:true},smartSetting()]]){
    const h=harness(options)
    try{
      await advanceFirst(h,setting)
      if(options.late){h.context.currentTime=14;h.releaseIncoming()}
      await wait(()=>h.starts.length===3)
      const early=h.starts[0].at+20-h.starts[2].at
      assert.ok(early<=6.001,JSON.stringify({options,early}))
      if(typeof setting==='number')assert.ok(Math.abs(early-4)<.001)
    }finally{h.cleanup()}
  }
})
