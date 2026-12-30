import test from "node:test"
import assert from "node:assert/strict"
import {createPlayer} from "./engine.mjs"

// An <audio> element that does only what the player relies on.
class FakeAudio extends EventTarget {
  #src = ""
  currentTime = 0
  duration = NaN
  playbackRate = 1
  readyState = 0
  paused = true
  ended = false
  refuse = null
  get src() { return this.#src }
  set src(value) { this.#src = value; this.readyState = 0; this.currentTime = 0; this.ended = false; this.paused = true }
  getAttribute() { return this.#src }
  removeAttribute() { this.#src = "" }
  load() {}
  fire(type) { this.dispatchEvent(new Event(type)) }
  async play() {
    if (this.refuse) throw Object.assign(new Error(this.refuse), {name: this.refuse})
    this.paused = false
    this.fire("playing")
  }
  pause() { if (!this.paused) { this.paused = true; this.fire("pause") } }
  ready(duration) { this.duration = duration; this.readyState = 1; this.fire("loadedmetadata") }
  hear(seconds) {
    for (let s = 0; s < seconds; s++) { this.currentTime += 1; this.fire("timeupdate") }
  }
  finish() { this.ended = true; this.paused = true; this.fire("pause"); this.fire("ended") }
}

function setup(options = {}) {
  const audio = new FakeAudio()
  const stream = {
    attached: null, live: 0, resting: false,
    attach(_audio, src, {onReady, onFail}) { Object.assign(this, {attached: src, ready: onReady, fail: onFail}) },
    rest() { this.resting = true },
    wake() { this.resting = false },
    detach() { this.attached = null },
    edge() { return this.live },
  }
  const kept = {value: options.saved ?? null}
  const store = {get: () => kept.value, set: value => (kept.value = value)}
  const player = createPlayer({audio, stream, store, now: () => 1000, ...options})
  const reports = []
  player.on("progress", ({track, position, heard}) => reports.push([track.id, position, heard]))
  return {audio, stream, player, reports, kept}
}

const post = (id, more = {}) => ({id, kind: "post", src: `/${id}.m4a`, duration: 100, ...more})
const room = {id: "room:1", kind: "room", src: "/live.m3u8"}

test("plays, pauses and carries on from the same place", async () => {
  const {audio, player} = setup()
  await player.toggle(post("a"))
  audio.ready(100)
  audio.hear(7)
  assert.equal(player.state.status, "playing")
  player.toggle(post("a"))
  assert.equal(player.state.status, "paused")
  await player.toggle(post("a"))
  assert.equal(player.state.position, 7)
  assert.equal(audio.src, "/a.m4a")
})

test("switching away and back returns to where you were", async () => {
  const {audio, player} = setup()
  await player.play(post("a"))
  audio.ready(100)
  audio.hear(20)
  await player.play(post("b"))
  audio.ready(100)
  audio.hear(5)
  await player.play(post("a"))
  assert.equal(player.state.position, 20)
  audio.ready(100)
  assert.equal(audio.currentTime, 20)
})

test("carries on from another device, unless this one knows better", async () => {
  const {audio, player} = setup()
  await player.play(post("a"))
  audio.ready(100)
  audio.hear(4)
  player.pause()
  player.remember({a: 60, b: 45})
  await player.play(post("b"))
  assert.equal(player.state.position, 45)
  await player.play(post("a"))
  assert.equal(player.state.position, 4)
})

test("does not count the jump to the starting point as listening", async () => {
  const {audio, player, reports} = setup()
  await player.play(post("a"), {from: 50})
  audio.fire("timeupdate")
  assert.equal(player.state.position, 50, "holds the start while loading")
  audio.ready(100)
  audio.hear(10)
  assert.deepEqual(reports, [["a", 60, 10]])
})

test("reports every ten seconds heard, and the rest on pause", async () => {
  const {audio, player, reports} = setup()
  await player.play(post("a"))
  audio.ready(100)
  audio.hear(12)
  player.seek(80)
  audio.hear(3)
  player.pause()
  assert.deepEqual(reports, [["a", 10, 10], ["a", 83, 5]])
})

test("goes on to the next recording in the list, then stops", async () => {
  const {audio, player} = setup()
  const list = [post("a"), post("b")]
  await player.play(list[0], {list})
  audio.ready(100)
  assert.equal(player.upNext().id, "b")
  audio.finish()
  assert.equal(player.state.track.id, "b")
  audio.ready(100)
  audio.finish()
  assert.equal(player.state.status, "ended")
  await player.play()
  assert.equal(player.state.position, 0, "playing a finished one starts it over")
})

test("what started by itself does not drag the next one in", async () => {
  const {audio, player, kept} = setup()
  const list = [post("a"), post("b")]
  await player.play(list[0], {list, auto: true})
  audio.ready(100)
  audio.hear(11)
  assert.equal(kept.value, null, "nor is it offered again later")
  audio.finish()
  assert.equal(player.state.track.id, "a")
  assert.equal(player.state.status, "ended")
})

test("waits for a tap when the browser insists, and says when it cannot play", async () => {
  const {audio, player} = setup()
  audio.refuse = "NotAllowedError"
  assert.equal(await player.play(post("a")), false)
  assert.equal(player.state.status, "paused")
  audio.refuse = "NotSupportedError"
  await player.play(post("b"))
  assert.equal(player.state.status, "failed")
  audio.refuse = null
  await player.play(post("b"))
  assert.equal(player.state.status, "playing", "trying again loads it again")
})

test("skipping stays inside the recording", async () => {
  const {audio, player} = setup()
  await player.play(post("a"))
  audio.ready(100)
  player.skip(-15)
  assert.equal(audio.currentTime, 0)
  player.skip(500)
  assert.equal(audio.currentTime, 99.75)
})

test("a room plays live: no seeking, no speed, and a way back to now", async () => {
  const {audio, stream, player} = setup({rate: 1.5})
  await player.play(room)
  assert.equal(stream.attached, "/live.m3u8")
  assert.equal(audio.playbackRate, 1)
  stream.live = 40
  audio.currentTime = 10
  audio.fire("timeupdate")
  assert.equal(player.state.behind, 30)
  player.seek(5)
  assert.equal(audio.currentTime, 10)
  await player.catchUp()
  assert.equal(audio.currentTime, 40)
  assert.equal(player.state.behind, 0)
  stream.fail()
  assert.equal(player.state.status, "failed")
})

test("a paused room stops downloading and picks up at what is said now", async () => {
  const {audio, stream, player} = setup()
  await player.play(room)
  audio.currentTime = 10
  player.pause()
  assert.equal(stream.resting, true)
  stream.live = 400
  await player.toggle(room)
  assert.equal(stream.resting, false)
  assert.equal(audio.currentTime, 400)
})

test("a room that is still being fetched starts when it arrives, unless paused meanwhile", async () => {
  const {audio, stream, player} = setup()
  audio.play = () => new Promise(() => {}) // nothing to play yet
  player.play(room)
  assert.equal(player.state.status, "loading")
  let asked = 0
  audio.play = async () => { asked++ }
  player.pause()
  assert.equal(player.state.status, "paused")
  stream.ready()
  assert.equal(asked, 0)
  player.play(room)
  stream.ready()
  assert.equal(asked, 2)
})

test("speed applies to recordings and survives the next one", async () => {
  const {audio, player} = setup()
  await player.play(post("a"))
  player.speed()
  assert.equal(audio.playbackRate, 1.25)
  await player.play(post("b"))
  assert.equal(audio.playbackRate, 1.25)
})

test("a reload offers what was playing, without starting it", () => {
  const {audio, player} = setup({saved: {track: post("a"), position: 33, at: 900}})
  player.restore()
  assert.equal(player.state.status, "paused")
  assert.equal(player.state.position, 33)
  assert.equal(audio.paused, true)
})

test("closing forgets it", async () => {
  const {audio, player, kept} = setup()
  await player.play(post("a"))
  audio.ready(100)
  audio.hear(11)
  assert.equal(kept.value.position, 10)
  player.close()
  assert.equal(player.state.track, null)
  assert.equal(kept.value, null)
  assert.equal(audio.src, "")
})

test("a room that ends is heard to its last word, then closes", async () => {
  const {audio, stream, player, kept} = setup()
  await player.play(room)
  stream.ready()
  audio.hear(3)
  player.wrapUp()
  assert.equal(player.state.status, "playing")
  assert.equal(player.state.over, true)
  audio.hear(8)
  audio.finish()
  assert.equal(player.state.track, null)
  assert.equal(player.state.over, false)
  assert.equal(kept.value, null)
})

test("a room that ends while paused, or is paused in its last words, just closes", async () => {
  const {player} = setup()
  await player.play(room)
  player.pause()
  player.wrapUp()
  assert.equal(player.state.track, null)

  await player.play(room)
  player.wrapUp()
  player.pause()
  assert.equal(player.state.track, null)
})

test("a room ending does not touch a recording", async () => {
  const {player} = setup()
  await player.play(post("a"))
  player.wrapUp()
  assert.equal(player.state.over, false)
  assert.equal(player.state.status, "playing")
})
