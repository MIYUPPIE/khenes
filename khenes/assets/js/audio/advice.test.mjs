import test from "node:test"
import assert from "node:assert/strict"
import {advice, peakHold} from "./advice.mjs"

// The meter's scale: 0 at -55 dB, 1 at 0 dB.
const at = db => 1 + db / 55

test("ordinary speech is good, a whisper is quiet, shouting is too loud", () => {
  assert.equal(advice(at(-14)).level, "good")
  assert.equal(advice(at(-28)).level, "good")
  assert.equal(advice(at(-38)).level, "quiet")
  assert.equal(advice(at(-2)).level, "loud")
})

test("room noise alone is not a voice", () => {
  assert.equal(advice(at(-52)).level, "silent")
  assert.equal(advice(0).level, "silent")
})

test("a pause between sentences does not undo the last one", () => {
  const loudest = peakHold(3000)
  assert.equal(loudest(0.7, 0), 0.7)
  assert.equal(loudest(0.02, 1500), 0.7)
  assert.equal(loudest(0.02, 3500), 0.02)
})
