import test from 'node:test'
import assert from 'node:assert/strict'
import { overlapSeconds, previewGeometry } from '../apps/web/transition-editor.js'

test('Editor seconds, estimated beats and 4-beat bars', () => {
  assert.equal(overlapSeconds(2, 'seconds', null), 2)
  assert.equal(overlapSeconds(8, 'beats', 120), 4)
  assert.equal(overlapSeconds(2, 'bars', 120), 4)
  assert.ok(Number.isNaN(overlapSeconds(1, 'bars', null)))
  assert.deepEqual(previewGeometry(12, 12, 4), { outgoing: 600, incoming: 400 })
  assert.deepEqual(previewGeometry(12, 12, 0), { outgoing: 500, incoming: 500 })
})
