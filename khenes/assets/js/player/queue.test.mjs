import test from "node:test"
import assert from "node:assert/strict"
import {after, before, clock, listened, nearEnd, nextRate, restorable} from "./queue.mjs"

const queue = [{id: "a"}, {id: "b"}, {id: "c"}]

test("next and previous follow the list and stop at its ends", () => {
  assert.equal(after(queue, "a").id, "b")
  assert.equal(after(queue, "c"), null)
  assert.equal(before(queue, "b").id, "a")
  assert.equal(before(queue, "a"), null)
})

test("a track that is not in the list has no neighbours", () => {
  assert.equal(after(queue, "x"), null)
  assert.equal(before(queue, "x"), null)
  assert.equal(after([], "a"), null)
})

test("times read the way people write them", () => {
  assert.equal(clock(0), "0:00")
  assert.equal(clock(65.9), "1:05")
  assert.equal(clock(3725), "1:02:05")
  assert.equal(clock(NaN), "0:00")
  assert.equal(clock(-4), "0:00")
})

test("speed goes round and comes back to normal", () => {
  let rate = 1
  const seen = []
  do {
    seen.push((rate = nextRate(rate)))
  } while (rate !== 1)
  assert.deepEqual(seen, [1.25, 1.5, 1.75, 2, 0.75, 1])
  assert.equal(nextRate(9), 1)
})

test("only playing counts as listening", () => {
  assert.equal(listened(10, 10.25), 0.25)
  assert.equal(listened(10, 90), 0, "a jump forward")
  assert.equal(listened(90, 10), 0, "a jump back")
  assert.equal(listened(10, 12, 2), 1, "double speed")
})

test("the last seconds are the end", () => {
  assert.equal(nearEnd(98, 100), true)
  assert.equal(nearEnd(50, 100), false)
  assert.equal(nearEnd(50, 0), false, "length unknown")
})

test("offers yesterday evening's recording, not last week's, a finished one or a room", () => {
  const now = 1_000_000_000_000
  const track = {id: "a", kind: "post", src: "/a.m4a", duration: 100}
  assert.deepEqual(restorable({track, position: 40, at: now - 1000}, now), {track, position: 40})
  assert.equal(restorable({track, position: 40, at: now - 13 * 3600 * 1000}, now), null)
  assert.equal(restorable({track, position: 99, at: now}, now), null)
  assert.equal(restorable({track: {...track, kind: "room"}, position: 0, at: now}, now), null)
  assert.equal(restorable(null, now), null)
  assert.equal(restorable({track: "nonsense"}, now), null)
})
