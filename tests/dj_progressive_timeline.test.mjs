import {test} from 'node:test'
import assert from 'node:assert/strict'
import {createTimeline} from '../apps/web/timeline.js'
import {smartSetting} from '../apps/web/smart-transition.js'

const rate=48000, partSize=16*rate, setting=smartSetting()
const wait=async fn=>{
  for(let i=0;i<200;i++){
    const result=fn();if(result)return result
    await new Promise(resolve=>setTimeout(resolve,5))
  }
  throw Error('Timed out waiting for scheduler')
}
function harness({wrongVersion=false,late=false}={}){
  const beforeFetch=globalThis.fetch,beforeMatch=globalThis.matchMedia
  globalThis.matchMedia=()=>({matches:false})
  const starts=[],ramps=[],stops=[],handoffs=[]
  let resolver
  const blocked=new Promise(resolve=>{resolver=resolve})
  let plan={from:1,to:2,start:58,end:60,sourceVersion:'v1',targetVersion:'v2'}
  let choice={id:2,index:1}
  globalThis.fetch=async input=>{
    const url=new URL(input,'https://yam.test'),id=Number(url.pathname.split('/').at(-1))
    const part=Number(url.searchParams.get('part')),lead=part?rate:0
    const frames=partSize+lead+rate/4
    if(id===2&&late)await blocked
    const pcm=new Float32Array(frames).fill(.1)
    const buffer={id,part,length:frames,sampleRate:rate,numberOfChannels:2,getChannelData(){return pcm}}
    return {ok:true,headers:new Map([
      ['X-Yam-Frames',String(frames)],['X-Yam-Lead',String(lead)],['X-Yam-Window',String(partSize)],
      ['X-Yam-Source-Version',id===1?'v1':wrongVersion?'changed':'v2']
    ]),arrayBuffer:async()=>buffer}
  }
  const param=()=>({setValueAtTime:(v,t)=>ramps.push(['set',v,t]),
    linearRampToValueAtTime:(v,t)=>ramps.push(['ramp',v,t]),
    cancelScheduledValues:t=>ramps.push(['cancel',t]),setTargetAtTime(){}})
  const context={sampleRate:rate,currentTime:0,state:'running',createGain:()=>({gain:param(),connect(){},disconnect(){}}),
    createBufferSource:()=>({connect(){},disconnect(){},stop(){stops.push(this.buffer.id)},
      start(at,offset,duration){starts.push({at,offset,duration,id:this.buffer.id,part:this.buffer.part})}}),
    decodeAudioData:async value=>value}
  const tracks=new Map([[1,{id:1,duration:220,format:'wav'}],[2,{id:2,duration:92,format:'wav'}]])
  const timeline=createTimeline({context,input:{},tracks,next:()=>choice,queueNext:()=>choice,
    progressive:()=>true,earlyPlan:()=>plan,advance:(index,early)=>{handoffs.push({index,early});choice=null;return()=>{}},
    ended:()=>{},started:()=>{},tick:()=>{},fallback:()=>assert.fail('Unexpected fallback'),profile:'synthetic'})
  return {timeline,context,starts,ramps,stops,handoffs,release:resolver,
    clear(){plan=null;timeline.replan(setting)},
    cleanup(){resolver();timeline.stop();globalThis.fetch=beforeFetch;globalThis.matchMedia=beforeMatch}}
}
async function prime(h){
  h.timeline.start(1,48,false,setting)
  await wait(()=>h.starts.length===1)
  h.context.currentTime=.1
}

test('Progressive join uses prepared segmented outgoing and successor at 1x render time',async()=>{
  const h=harness()
  try{
    await prime(h)
    await wait(()=>h.starts.some(s=>s.id===2))
    const a=h.starts[0], b=h.starts.find(s=>s.id===2)
    assert.equal(a.part,3)
    assert.equal(a.duration,16)
    assert.equal(b.offset,0)
    assert.ok(Math.abs(b.at-a.at-10)<.002)
    assert.ok(h.ramps.some(([op,v,t])=>op==='ramp'&&v===0&&Math.abs(t-(a.at+12))<.002))
    h.context.currentTime=b.at+.02
    await wait(()=>h.handoffs.length)
    assert.deepEqual(h.handoffs,[{index:1,early:true}])
    h.context.currentTime=a.at+12.02
    await wait(()=>h.stops.includes(1))
  }finally{h.cleanup()}
})

test('Unstarted early join can be cancelled without cutting original source',async()=>{
  const h=harness()
  try{
    await prime(h)
    await wait(()=>h.starts.some(s=>s.id===2))
    h.clear()
    assert.ok(h.stops.includes(2))
    h.context.currentTime=16.5
    await wait(()=>h.starts.some(s=>s.id===1&&s.part===4))
    assert.equal(h.handoffs.length,0)
    assert.ok(!h.stops.includes(1))
  }finally{h.cleanup()}
})

test('Changed version or late successor never authorizes early cut',async()=>{
  for(const options of [{wrongVersion:true},{late:true}]){
    const h=harness(options)
    try{
      await prime(h)
      if(options.late){h.context.currentTime=11;h.release()}
      h.context.currentTime=16.5
      await wait(()=>h.starts.some(s=>s.id===1&&s.part===4))
      assert.equal(h.handoffs.length,0)
      assert.ok(!h.ramps.some(([op,v])=>op==='ramp'&&v===0))
      assert.ok(!h.starts.some(s=>s.id===2))
    }finally{h.cleanup()}
  }
})

test('New explicit seek fences stale early decode',async()=>{
  const h=harness({late:true})
  try{
    await prime(h)
    await new Promise(resolve=>setTimeout(resolve,150))
    h.timeline.start(1,90,false,setting)
    h.release()
    await wait(()=>h.starts.some(s=>s.id===1&&s.part===5))
    assert.ok(!h.starts.some(s=>s.id===2))
    assert.equal(h.handoffs.length,0)
  }finally{h.cleanup()}
})
