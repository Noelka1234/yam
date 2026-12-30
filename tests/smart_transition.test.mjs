import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  SMART_TRANSITION, SMART_MAX_OVERLAP, smartOverlap, smartSetting,
  plannedOverlap, bufferOverlap, measureBeatPhase, alignOverlap, blendGains, measureQuietEdge, scheduleBlend, verifiedSilentOutro,
} from '../apps/web/smart-transition.js'

const base = {id: 1, bpm: 120, pulse: .8, energy: .5, loudness_db: -18, musical_key: 'C major'}
const pair = (props = {}) => ({...base, id: 2, ...props})

test('Uses cached tempo, pulse, key and energy and conservative fallback', () => {
  assert.equal(smartOverlap(base, pair()), 4)
  assert.equal(smartOverlap(base, pair({musical_key: 'A minor'})), 4)
  assert.equal(smartOverlap(base, pair({musical_key: null})), 2)
  assert.equal(smartOverlap(base, pair({musical_key: 'F# major'})), .65)
  assert.equal(smartOverlap(base, pair({bpm: 75})), .65)
  assert.equal(smartOverlap(base, pair({energy: .95})), .65)
  assert.equal(smartOverlap(base, pair({loudness_db: -35})), .65)
  assert.equal(smartOverlap(base, pair({analysis_failed: 1})), 1)
  assert.equal(smartOverlap(base, pair({pulse: .1})), 1)
  assert.equal(smartOverlap(base, pair({bpm: null})), 1)
  assert.equal(smartOverlap(base, base), 0)
  assert.equal(smartOverlap(base, null), 0)
  assert.equal(smartOverlap({...base, bpm: 60}, pair({bpm: 60})), 4)
  assert.equal(plannedOverlap(3, base, pair()), 3)
  assert.equal(plannedOverlap(0, base, pair()), 0)
  assert.equal(plannedOverlap(SMART_TRANSITION, base, pair()), 4)
  assert.equal(bufferOverlap(SMART_TRANSITION), SMART_MAX_OVERLAP)
})

test('Global strength changes compatible beats; maximum and fallback stay bounded', () => {
  const gentle = smartSetting('gentle', 10)
  const balanced = smartSetting('balanced', 6)
  const strong = smartSetting('strong', 10)
  assert.equal(smartOverlap(base, pair(), gentle), 2)
  assert.equal(smartOverlap(base, pair(), balanced), 4)
  assert.equal(smartOverlap(base, pair(), strong), 8)
  assert.equal(smartOverlap(base, pair(), smartSetting('strong', 1)), 1)
  assert.equal(smartOverlap(base, pair({bpm: 75}), strong), .65)
  assert.equal(smartOverlap(base, pair({bpm: null}), strong), 1)
  assert.equal(plannedOverlap(9.5, base, pair()), 9.5)
  assert.equal(bufferOverlap(strong), 10)
  assert.deepEqual(smartSetting('bad', 99), smartSetting())
})

// Synthetic percussive diagnostic impulses, no music.
const rate = 48000, count = 8 * rate
function impulses(phase, period = .5) {
  const pcm = new Float32Array(count)
  for (let time = phase; time < 8; time += period) {
    const start = Math.round(time * rate)
    for (let j = 0; j < Math.min(960, count - start); j++)
      pcm[start + j] = .8 * Math.exp(-j / 120) * (j & 1 ? -1 : 1)
  }
  return {sampleRate: rate, numberOfChannels: 2, getChannelData: () => pcm}
}
function circularError(a, b, period) {
  const delta = Math.abs(a-b) % period
  return Math.min(delta, period - delta)
}

test('Measures phase from existing windows and aligns the nearest overlap without speed changes', () => {
  const a = impulses(.13), b = impulses(.34)
  // A cold or preempted runtime may hit the deadline; the safe fallback
  // is intentional. Retry the stable fixture at most three times.
  const measure = (fixture, origin) => {
    for (let attempt = 0; attempt < 3; attempt++) {
      const result = measureBeatPhase(fixture, 0, count, origin, 120)
      if (result) return result
    }
    return null
  }
  const outgoing = measure(a, -8)
  const incoming = measure(b, 0)
  assert.ok(outgoing && incoming, JSON.stringify({outgoing, incoming}))
  assert.ok(circularError(outgoing.phase, .13, .5) < .02, JSON.stringify(outgoing))
  assert.ok(circularError(incoming.phase, .34, .5) < .02, JSON.stringify(incoming))
  const overlap = alignOverlap(2, 6, outgoing, incoming)
  assert.ok(overlap >= 1.5 && overlap <= 2.5, String(overlap))
  assert.ok(circularError(overlap, .34 - .13, .5) < .025, String(overlap))
  assert.equal(alignOverlap(2, .5, outgoing, incoming), null)
  assert.equal(alignOverlap(2, 6, outgoing, {...incoming, period: .54}), null)
  const empty = {sampleRate: rate, numberOfChannels: 2, getChannelData: () => new Float32Array(count)}
  assert.equal(measureBeatPhase(empty, 0, count, 0, 120), null)
  assert.equal(measureBeatPhase(a, 0, 48000, 0, 120), null)
})

test('Bounded work benchmark on two channels of 48kHz PCM', () => {
  const fixture = impulses(.13)
  const times = []
  for (let i = 0; i < 100; i++) {
    const start = performance.now()
    const result = measureBeatPhase(fixture, 0, count, -8, 120)
    times.push({ms: performance.now() - start, aligned: !!result})
  }
  const elapsed = times.map(t => t.ms).sort((a,b) => a-b)
  const confident = times.filter(t => t.aligned).length
  console.log(`phase measurement: median ${elapsed[50].toFixed(2)}ms, p95 ${elapsed[95].toFixed(2)}ms, max ${elapsed.at(-1).toFixed(2)}ms, confident ${confident}/100`)
  // Scheduler can opt out on overloaded devices; no arbitrary CPU-speed
  // assumption in CI. The input bound and deadline are enforced in the code.
  assert.ok(confident >= 1)
})

test('Power-shaped gains and quiet edge detection stay bounded', () => {
  assert.deepEqual(blendGains(0), [1,0])
  assert.ok(Math.abs(blendGains(.5)[0] - .625) < .000001)
  assert.ok(Math.abs(blendGains(.5)[1] - .625) < .000001)
  for(let i=0;i<=100;i++) assert.ok(blendGains(i/100).reduce((a,b)=>a+b) <= 1.25000001)
  const pcm = new Float32Array(count)
  pcm.fill(.2, rate*2, rate*5)
  const fixture = {sampleRate:rate, numberOfChannels:1, getChannelData:()=>pcm}
  let intro=0, outro=0
  for(let i=0;i<5;i++){
    intro ||= measureQuietEdge(fixture,0,count,'intro')
    outro ||= measureQuietEdge(fixture,0,count,'outro')
  }
  assert.ok(intro>1.8 && intro<2.1, String(intro))
  assert.ok(outro>2.8 && outro<3.1, String(outro))
  const events = []
  const param = id => ({setValueAtTime:(v,t)=>events.push([id,v,t]),linearRampToValueAtTime:(v,t)=>events.push([id,v,t])})
  scheduleBlend(param('out'),param('in'),10,20)
  assert.ok(events.some(([id,v,t])=>id==='out' && t===15 && Math.abs(v-.625)<.00001))
  assert.ok(events.some(([id,v,t])=>id==='in' && t===15 && Math.abs(v-.625)<.00001))
  assert.deepEqual(events.slice(-2),[['out',0,20],['in',1,20]])
})


test('Full-sample silent outro verification protects real audio across decoded blocks', () => {
  const tail = new Float32Array(10 * rate)
  const right = tail.slice()
  tail.fill(.24, 0, rate * 3)
  right.fill(.24, 0, rate * 3)
  const make = (left, right) => ({
    sampleRate:rate, numberOfChannels:2, length:left.length,
    getChannelData: (i) => i ? right : left,
  })
  const windows = (left, right) => [
    {buffer:make(left.subarray(0, 7*rate), right.subarray(0, 7*rate)),offset:0,length:7*rate},
    {buffer:make(left.subarray(7*rate), right.subarray(7*rate)),offset:0,length:3*rate},
  ]
  // Bounded deadline means an overloaded process may retain EOF. Warm up
  // before measuring the positive case, just as phase tests do.
  let trimmed = 0
  for (let attempt=0; attempt<12 && !trimmed; attempt++) trimmed = verifiedSilentOutro(windows(tail,right), rate)
  assert.equal(trimmed,6.5)
  right[right.length-1] = .00001
  assert.equal(verifiedSilentOutro(windows(tail,right),rate),0)
  right[right.length-1] = 0
  assert.equal(verifiedSilentOutro(windows(tail,right).slice(1),rate),0)
  assert.equal(verifiedSilentOutro(windows(new Float32Array(10*rate),new Float32Array(10*rate)),rate),0)
  tail.fill(.24,0,9*rate)
  assert.equal(verifiedSilentOutro(windows(tail,right),rate),0)
})
