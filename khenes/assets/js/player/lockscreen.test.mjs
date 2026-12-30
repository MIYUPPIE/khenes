import test from "node:test"
import assert from "node:assert/strict"
import {lockscreen} from "./lockscreen.mjs"

function setup({speaking = () => false} = {}) {
  const listeners = {}
  const calls = []
  const player = {
    state: {track: null, status: "idle", position: 0, duration: 0, rate: 1, hold: null},
    on: (event, fn) => (listeners[event] ??= []).push(fn),
    upNext: () => null,
    ...Object.fromEntries(["play", "pause", "close", "skip", "seek", "next", "previous", "resume"].map(name => [name, (...args) => calls.push([name, ...args])])),
  }
  const session = {
    handlers: {}, position: null, metadata: null, playbackState: "none",
    setActionHandler(action, fn) {
      if (action === "stop") throw new TypeError("this browser does not know it")
      this.handlers[action] = fn
    },
    setPositionState(position = null) { this.position = position },
  }
  const audioSession = Object.assign(new EventTarget(), {type: "auto", state: "inactive"})
  class Metadata { constructor(all) { Object.assign(this, all) } }
  const screen = lockscreen({player, session, audioSession, Metadata, speaking})
  const now = (event, changes) => {
    Object.assign(player.state, changes)
    listeners[event]?.forEach(fn => fn(player.state))
  }
  const phone = state => {
    audioSession.state = state
    audioSession.dispatchEvent(new Event("statechange"))
  }
  return {player, session, audioSession, screen, now, phone, calls}
}

const room = {id: "room:1", kind: "room", title: "Sunday service", by: "Ada", art: "/ada.jpg"}
const post = {id: "a", kind: "post", title: "A story", by: "Ada"}

test("a room has play and pause, a recording can be moved through", () => {
  const {session, now, calls} = setup()
  now("track", {track: room})
  assert.equal(session.handlers.seekto, null)
  assert.equal(session.handlers.seekforward, null)
  session.handlers.pause()
  now("track", {track: post})
  session.handlers.seekto({seekTime: 12})
  session.handlers.seekbackward()
  assert.deepEqual(calls, [["pause"], ["seek", 12], ["skip", -15]])
})

test("it is a radio, not a game, except while the microphone is open", () => {
  let on = false
  const {audioSession, screen, now} = setup({speaking: () => on})
  now("track", {track: room})
  assert.equal(audioSession.type, "playback")
  on = true
  screen.kind()
  assert.equal(audioSession.type, "play-and-record")
  on = false
  now("track", {track: null})
  assert.equal(audioSession.type, "auto")
})

test("the phone is never told that a room stopped while it is waiting for sound", () => {
  const {session, now} = setup()
  for (const status of ["loading", "playing", "loading"]) {
    now("change", {track: room, status})
    assert.equal(session.playbackState, "playing")
  }
  now("change", {status: "paused"})
  assert.equal(session.playbackState, "paused")
  now("change", {track: null, status: "idle"})
  assert.equal(session.playbackState, "none")
  assert.equal(session.metadata, null)
})

test("it says what is on, and that it has not begun", () => {
  const {session, now} = setup()
  now("change", {track: room, status: "playing", hold: "start"})
  assert.equal(session.metadata.album, "Starts soon on Khenes")
  assert.deepEqual(session.metadata.artwork, [{src: "/ada.jpg"}])
  now("change", {hold: null})
  assert.equal(session.metadata.album, "Live on Khenes")
  now("change", {track: post})
  assert.equal(session.metadata.artwork.length, 2, "our own mark when there is no picture")
})

test("where a recording is, and nothing of the kind for a room", () => {
  const {session, now} = setup()
  now("change", {track: post, status: "playing", duration: 100, position: 100.2, rate: 1.5})
  assert.deepEqual(session.position, {duration: 100, position: 100, playbackRate: 1.5})
  now("change", {track: room, duration: 0})
  assert.equal(session.position, null)
})

test("after a phone call it goes on, and after anything else it does not", () => {
  const {phone, calls} = setup()
  phone("active")
  assert.deepEqual(calls, [])
  phone("interrupted")
  phone("active")
  phone("active")
  assert.deepEqual(calls, [["resume"]])
})

test("a browser with none of this is fine", () => {
  const player = {state: {track: null}, on() {}, upNext: () => null}
  assert.ok(lockscreen({player}))
})
