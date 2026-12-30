import test from "node:test"
import assert from "node:assert/strict"
import {apple, createStream, newest} from "./stream.mjs"

const playlist = (first, count, over = false) =>
  ["#EXTM3U", `#EXT-X-MEDIA-SEQUENCE:${first}`, '#EXT-X-MAP:URI="h.mp4"',
    ...Array.from({length: count}, (_, i) => `#EXTINF:3.98,\ns${first + i}.m4s`), ...(over ? ["#EXT-X-ENDLIST"] : [])].join("\n")

class Element extends EventTarget {
  src = ""
  seekable = {length: 0}
  constructor(hls = "maybe") { super(); this.canPlayType = () => hls }
  fire(type) { this.dispatchEvent(new Event(type)) }
}

class FakeHls {
  static Events = {ERROR: "error", MANIFEST_PARSED: "parsed"}
  static ErrorTypes = {NETWORK_ERROR: "network", MEDIA_ERROR: "media"}
  static isSupported = () => true
  static made = []
  handlers = {}
  loads = 0
  constructor() { FakeHls.made.push(this) }
  on(event, fn) { this.handlers[event] = fn }
  loadSource(src) { this.src = src }
  attachMedia() {}
  startLoad() { this.loads++ }
  stopLoad() {}
  recoverMediaError() { this.recovered = true }
  destroy() { this.destroyed = true }
  fail(type) { this.handlers.error("error", {fatal: true, type}) }
  parse() { this.handlers.parsed() }
}

// Timers that are run by hand.
function setup(options = {}) {
  FakeHls.made = []
  const timers = []
  const stream = createStream({
    loadHls: async () => FakeHls,
    later: (fn, ms) => timers.push({fn, ms}) && timers.at(-1),
    never: timer => timer && timers.splice(timers.indexOf(timer) >>> 0, 1),
    ...options,
  })
  const next = async () => {
    const {fn, ms} = timers.shift()
    await fn()
    return ms
  }
  const heard = {ready: 0, failed: 0}
  const how = {onReady: () => heard.ready++, onFail: () => heard.failed++}
  return {stream, timers, next, heard, how}
}

test("Safari on every Apple device plays it itself, whatever other browsers claim", async () => {
  assert.equal(apple({vendor: "Apple Computer, Inc."}), true)
  assert.equal(apple({vendor: "Google Inc."}), false)
  assert.equal(apple(undefined), false)

  const iphone = new Element()
  const mine = setup({native: true, loadHls: () => assert.fail("no need for hls.js")})
  await mine.stream.attach(iphone, "/live.m3u8", mine.how)
  assert.equal(iphone.src, "/live.m3u8")
  assert.equal(mine.heard.ready, 1)

  const chrome = new Element("maybe")
  const other = setup({native: false})
  await other.stream.attach(chrome, "/live.m3u8", other.how)
  assert.equal(chrome.src, "")
  assert.equal(FakeHls.made[0].src, "/live.m3u8")
})

test("tries again, further and further apart, then says it cannot", async () => {
  const phone = new Element()
  const {stream, timers, next, heard, how} = setup({native: true})
  await stream.attach(phone, "/live.m3u8", how)
  const waits = []
  while (!heard.failed) {
    phone.fire("error")
    if (timers.length) waits.push(await next())
  }
  assert.deepEqual(waits, [1000, 1500, 2000, 3000, 5000, 8000])
})

test("sound in between starts the counting over", async () => {
  const phone = new Element()
  const {stream, next, heard, how} = setup({native: true})
  await stream.attach(phone, "/live.m3u8", how)
  for (let i = 0; i < 20; i++) {
    phone.fire("error")
    await next()
    phone.fire("playing")
  }
  assert.equal(heard.failed, 0)
})

test("a gap in the connection keeps the place, a playlist that never came starts over", async () => {
  const {stream, next, how} = setup()
  await stream.attach(new Element(), "/live.m3u8", how)
  const [first] = FakeHls.made
  first.fail("network")
  await next()
  assert.equal(first.destroyed, true)

  const second = FakeHls.made[1]
  second.parse()
  second.fail("network")
  await next()
  assert.equal(second.destroyed, undefined)
  assert.equal(second.loads, 1)
  second.fail("media")
  assert.equal(second.recovered, true)
})

test("nothing happens after leaving", async () => {
  const phone = new Element()
  const {stream, timers, heard, how} = setup({native: true})
  await stream.attach(phone, "/live.m3u8", how)
  phone.fire("error")
  stream.detach()
  assert.equal(timers.length, 0)
  phone.fire("error")
  assert.equal(timers.length, 0)
  assert.equal(heard.failed, 0)
})

test("no connection to fetch the player with is a failure like any other", async () => {
  const {stream, heard, how} = setup({loadHls: () => Promise.reject(new Error("offline"))})
  await stream.attach(new Element(""), "/live.m3u8", how)
  assert.equal(heard.failed, 1)
})

test("reads how far a playlist has got", () => {
  assert.deepEqual(newest(playlist(0, 3)), {last: 2, over: false})
  assert.deepEqual(newest(playlist(120, 45, true)), {last: 164, over: true})
  assert.deepEqual(newest(""), {last: -1, over: false})
})

// Answers to one look after another; null is no connection, "" a 404.
function looking(answers, how) {
  const said = []
  const {stream, next} = setup({
    get: async () => {
      const answer = answers.shift()
      if (answer === null) throw new TypeError("offline")
      return {ok: answer !== "", text: async () => answer}
    },
  })
  const stop = stream.watch("/live.m3u8", {onAir: () => said.push("air"), onOver: () => said.push("over"), ...how})
  const settle = () => new Promise(r => setImmediate(r))
  return {said, stop, async look() { await settle(); await next(); await settle() }, settle}
}

test("a room that has not begun: the first sound is the beginning", async () => {
  const {said, look} = looking(["", null, "", playlist(0, 1)], {moving: false})
  for (let i = 0; i < 2; i++) await look()
  assert.deepEqual(said, [])
  await look()
  assert.deepEqual(said, ["air"])
})

test("a room whose host dropped out: only something new counts", async () => {
  const {said, look} = looking([null, playlist(10, 45), playlist(10, 45), playlist(11, 45)], {moving: true})
  for (let i = 0; i < 2; i++) await look()
  assert.deepEqual(said, [])
  await look()
  assert.deepEqual(said, ["air"])
})

test("a room that ended meanwhile, and one nobody waits for any more", async () => {
  const ended = looking([playlist(10, 45, true)], {moving: true})
  await ended.settle()
  assert.deepEqual(ended.said, ["over"])

  const left = looking([playlist(0, 1)], {moving: false})
  left.stop()
  await left.settle()
  assert.deepEqual(left.said, [])
})
