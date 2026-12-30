import assert from "node:assert/strict"
import {test} from "node:test"
import {createOutbox} from "./outbox.mjs"

const data = text => new TextEncoder().encode(text).buffer
const read = piece => [new DataView(piece).getUint32(0), new TextDecoder().decode(piece.slice(4))]
const box = () => {
  const sent = []
  return {sent, outbox: createOutbox(piece => sent.push(read(piece)))}
}

test("pieces go out numbered and in order, however long each takes to read", async () => {
  const {sent, outbox} = box()
  outbox.resume(0)
  outbox.add(new Promise(done => setTimeout(() => done(data("slow")), 15)))
  outbox.add(data("quick"))
  await outbox.empty()
  assert.deepEqual(sent, [[0, "slow"], [1, "quick"]])
})

test("nothing said while the line is down is lost", async () => {
  const {sent, outbox} = box()
  outbox.resume(0)
  await outbox.add(data("a"))
  outbox.hold()
  await outbox.add(data("b"))
  await outbox.add(data("c"))
  assert.deepEqual(sent, [[0, "a"]])
  outbox.resume(1)
  assert.deepEqual(sent, [[0, "a"], [1, "b"], [2, "c"]])
})

test("a piece that went down with the line is sent again", async () => {
  const {sent, outbox} = box()
  outbox.resume(0)
  for (const x of "abc") await outbox.add(data(x))
  outbox.hold()
  sent.length = 0
  outbox.resume(1) // the server never got b and c
  assert.deepEqual(sent, [[1, "b"], [2, "c"]])
})

test("it keeps a minute and a half, not a whole service", async () => {
  const {sent, outbox} = box()
  for (let i = 0; i < 200; i++) outbox.add(data("x"))
  await outbox.empty()
  assert.equal(outbox.resume(110), true)
  assert.equal(sent.length, 90)
  assert.equal(sent[0][0], 110)
})

test("a hole in the recording is refused, not sent", async () => {
  const {sent, outbox} = box()
  for (let i = 0; i < 200; i++) outbox.add(data("x"))
  await outbox.empty()
  assert.equal(outbox.resume(0), false)
  assert.deepEqual(sent, [])
})
