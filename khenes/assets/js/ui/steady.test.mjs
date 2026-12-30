import test from "node:test"
import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import {steady} from "./steady.mjs"

test("the page starts over when nobody is listening, and only then", () => {
  let busy = true
  const calls = []
  const socket = {reloadWithJitter(view, log) { calls.push([this === socket, view, log]) }}
  assert.equal(steady(socket, () => busy), true)
  socket.reloadWithJitter("page")
  assert.deepEqual(calls, [])
  busy = false
  socket.reloadWithJitter("page", "log")
  assert.deepEqual(calls, [[true, "page", "log"]])
})

// It is not part of what LiveView promises. If an update renames it, a locked
// phone would go silent again and nothing else would say why.
test("LiveView still starts over through the function this replaces", () => {
  const source = readFileSync("deps/phoenix_live_view/priv/static/phoenix_live_view.esm.js", "utf8")
  assert.match(source, /^ {2}reloadWithJitter\(view, log\) \{/m)
  assert.ok(source.match(/this\.liveSocket\.reloadWithJitter\(this/g).length >= 2)
})
