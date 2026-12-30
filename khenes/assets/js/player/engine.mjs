// The one player. A single audio element outlives every page (LiveView swaps
// the page around it), so what someone chose to hear keeps playing while they
// read, scroll and move about.
//
// It knows nothing about the page: `page.js` paints it, `lockscreen.mjs` puts it
// on the lock screen and `hooks/dock.js` talks to the server. Everything it needs
// from the browser is passed in, which is how engine.test.mjs runs it without one.
//
// A room must go on in a locked phone. Phones put a page to sleep once it is
// silent, and a page asleep cannot notice that there is something to hear again.
// So a room is never silent while someone wants to hear it: when it has not begun,
// or no sound arrives for a while, the same audio element plays a quiet tone
// (`hold`) until it does. It has to be the same one, because that is the one the
// person allowed to make sound.
import {after, before, listened, nearEnd, nextRate, restorable} from "./queue.mjs"

const REPORT_EVERY = 10 // seconds of listening between reports
const BEHIND = 12 // seconds behind the broadcast before it is worth saying
// How long a room may be silent before the tone comes in. A locked phone is less
// patient than a person.
const PATIENCE_MS = 12_000
const PATIENCE_LOCKED_MS = 5_000
const MOST_PATIENCE_MS = 60_000
const SETTLED_MS = 20_000 // of sound, before a connection counts as good again
const GIVE_UP_MS = 3 * 60 * 60 * 1000
const STALE_MS = 30_000 // paused for longer than this, a room is tuned in afresh

export function createPlayer({
  audio, stream, store, rate = 1, now = Date.now,
  tone = () => "/audio/waiting.m4a", locked = () => false,
}) {
  const state = {
    track: null,
    status: "idle", // idle, loading, playing, paused, ended, failed
    position: 0,
    duration: 0,
    rate,
    auto: false, // started by scrolling to it, not by a person
    behind: 0,
    over: false, // a room that has ended, playing its last words
    hold: null, // why the tone plays instead: "start" before it begins, "line" when it is lost
  }
  const listeners = {}
  const left = new Map() // recording id -> where it was left, in seconds
  let queue = []
  let seen = 0 // playhead at the last look
  let heard = 0 // seconds heard since the last report
  let startAt = 0 // where to begin once the browser knows the length
  let stopWatching = null
  let heldSince = 0
  let pausedAt = 0
  let asked = false // the pause that is about to be reported was asked for
  let cutOff = false // it was not: a phone call, say
  // The last sign of sound from a room, how long there has been some, and how
  // often it was lost before it settled.
  let quiet = {at: 0, time: 0, since: 0, lost: 0}

  const emit = (event, detail) => listeners[event]?.forEach(fn => fn(detail))
  const isRoom = () => state.track?.kind === "room"

  function set(changes) {
    Object.assign(state, changes)
    emit("change", state)
  }

  function report() {
    const {track, position} = state
    if (!track) return
    if (track.kind === "post") {
      const done = nearEnd(position, state.duration)
      done ? left.delete(track.id) : left.set(track.id, position)
      if (!state.auto) store?.set({track, position, at: now()})
    }
    if (heard >= 1) emit("progress", {track, position, heard})
    heard = 0
  }

  function load(track, from) {
    report()
    stream.detach()
    release()
    startAt = track.kind === "room" ? 0 : (from ?? left.get(track.id) ?? track.position ?? 0)
    seen = startAt
    set({track, status: "loading", position: startAt, duration: track.duration || 0, behind: 0, auto: false, over: false})
    quiet = {at: now(), time: 0, since: now(), lost: 0}
    emit("track", state)

    if (track.kind !== "room") audio.src = track.src
    else if (track.waiting) hold("start")
    else tune()
    rated()
  }

  // ── The sound of a room, and the tone while there is none ─────────────

  function tune() {
    release()
    // Empty the element first, or it would play on with what was in it while the
    // broadcast is being fetched.
    empty()
    quiet = {...quiet, at: now(), time: 0, since: now()}
    stream.attach(audio, state.track.src, {
      onReady: () => state.status === "loading" && start(),
      onFail: lost,
    })
  }

  function hold(why) {
    stream.detach()
    release()
    heldSince ||= now()
    set({hold: why, behind: 0, status: "loading"})
    audio.loop = true
    audio.src = tone()
    stopWatching = stream.watch(state.track.src, {
      moving: why === "line",
      onAir() {
        heldSince = 0
        state.track.waiting = false
        set({status: "loading"})
        tune()
        emit("air", state)
        start()
      },
      onOver: close,
    })
  }

  // Back to the element as everything else expects it.
  function release() {
    stopWatching?.()
    stopWatching = null
    audio.loop = false
    if (state.hold) set({hold: null})
  }

  function lost() {
    if (!isRoom() || state.hold) return
    // Its last words will not come any more.
    if (state.over) return close()
    quiet.lost += 1
    // They paused it. Pressing play tries again.
    if (!wanted()) return stream.detach()
    hold("line")
    start()
  }

  const wanted = () => ["playing", "loading"].includes(state.status)

  // Once a second. Not every browser says that a live stream ran dry, so this
  // looks whether time still passes in it. A slow connection gets longer each
  // time: starting over would only make it slower.
  function beat() {
    if (!isRoom() || !wanted()) return (quiet.at = now())
    if (state.hold) return now() - heldSince > GIVE_UP_MS && giveUp()
    if (audio.currentTime !== quiet.time) {
      quiet.time = audio.currentTime
      quiet.at = now()
      if (now() - quiet.since > SETTLED_MS) quiet.lost = 0
      return
    }
    const patience = (locked() ? PATIENCE_LOCKED_MS : PATIENCE_MS) * 2 ** quiet.lost
    if (now() - quiet.at > Math.min(patience, MOST_PATIENCE_MS)) lost()
  }

  function giveUp() {
    heldSince = 0
    release()
    empty()
    set({status: "failed"})
  }

  function empty() {
    audio.removeAttribute("src")
    audio.load()
  }

  const rated = () => {
    audio.playbackRate = isRoom() ? 1 : state.rate
  }

  async function play(track, {from, auto = false, list} = {}) {
    if (list) queue = list
    if (track && (track.id !== state.track?.id || state.status === "failed")) load(track, from)
    else if (from !== undefined) seek(from)
    else if (state.status === "ended") seek(0)
    else if (isRoom() && state.status === "paused") comeBack()
    if (!state.track) return false

    state.auto = auto
    if (state.status !== "playing") set({status: "loading"})
    return start()
  }

  async function start() {
    try {
      await audio.play()
      return true
    } catch (error) {
      // Another track replaced this one before it could start.
      if (error?.name === "AbortError") return false
      // The browser wants a tap first (NotAllowedError), or cannot play it.
      if (state.status === "loading") set({status: error?.name === "NotAllowedError" ? "paused" : "failed"})
      return false
    }
  }

  // A room is picked up at what is being said now. After a longer pause what the
  // browser remembers of it is no use any more.
  function comeBack() {
    if (state.hold) return hold(state.hold)
    if (now() - pausedAt > STALE_MS) tune()
    else toNow()
  }

  // The phone took the sound away for something else, and gives it back.
  const resume = () => (cutOff && state.status === "paused" ? play() : Promise.resolve(false))

  function pause() {
    asked = !audio.paused
    // Nothing is sounding yet, so the browser will not say it stopped.
    if (state.status === "loading") set({status: "paused"})
    audio.pause()
  }

  function toggle(track, options) {
    const same = !track || track.id === state.track?.id
    if (same && ["playing", "loading"].includes(state.status)) return pause()
    return play(track ?? state.track, options)
  }

  function seek(seconds) {
    if (!state.track || isRoom()) return
    const end = state.duration || Infinity
    const to = Math.min(Math.max(0, seconds), Math.max(0, end - 0.25))
    if (audio.readyState > 0) audio.currentTime = to
    else startAt = to
    seen = to
    set({position: to, status: state.status === "ended" ? "paused" : state.status})
  }

  const skip = by => seek(state.position + by)

  function speed(to = nextRate(state.rate)) {
    set({rate: to})
    rated()
    emit("rate", to)
  }

  // Back to what is being said now. Also where a paused room picks up again:
  // nobody wants to hear a live room ten minutes late.
  function toNow() {
    stream.wake()
    const edge = stream.edge(audio)
    if (edge) audio.currentTime = edge
    seen = audio.currentTime
    set({behind: 0})
  }

  function catchUp() {
    toNow()
    return play()
  }

  function close() {
    report()
    stream.detach()
    release()
    heldSince = 0
    audio.pause()
    empty()
    queue = []
    set({track: null, status: "idle", position: 0, duration: 0, auto: false, behind: 0, over: false})
    store?.set(null)
    emit("track", state)
  }

  // The room this is has ended. A listener is some seconds behind it, so the
  // sound runs out by itself instead of stopping in the middle of a sentence.
  function wrapUp() {
    if (!isRoom()) return
    if (wanted() && !state.hold) set({over: true})
    else close()
  }

  const step = track => (track ? play(track) : Promise.resolve(false))
  const next = () => step(after(queue, state.track?.id))
  const previous = () => (state.position > 5 ? seek(0) : step(before(queue, state.track?.id)))

  audio.addEventListener("loadedmetadata", () => {
    if (isRoom()) return
    if (startAt > 0) audio.currentTime = startAt
    startAt = 0
    if (Number.isFinite(audio.duration)) set({duration: audio.duration})
  })
  audio.addEventListener("playing", () => {
    cutOff = false
    set({status: "playing"})
  })
  audio.addEventListener("waiting", () => state.status === "playing" && set({status: "loading"}))
  audio.addEventListener("pause", () => {
    if (!state.track || audio.ended || state.status === "failed") return
    if (state.over) return close()
    cutOff = !asked
    asked = false
    pausedAt = now()
    set({status: "paused"})
    report()
    // Do not spend someone's data on a room they are not hearing.
    stopWatching?.()
    if (isRoom()) stream.rest()
  })
  audio.addEventListener("timeupdate", () => {
    // Before the browser reaches the starting point it reports zero. The tone is
    // not listening.
    if (!state.track || startAt > 0 || state.hold) return
    heard += listened(seen, audio.currentTime, audio.playbackRate)
    seen = audio.currentTime
    state.position = seen
    if (isRoom()) {
      const behind = (stream.edge(audio) || seen) - seen
      state.behind = behind > BEHIND ? behind : 0
    }
    emit("time", state)
    if (heard >= REPORT_EVERY) report()
  })
  audio.addEventListener("ended", () => {
    if (state.hold) return
    if (isRoom()) return close()
    state.position = state.duration
    report()
    const following = state.auto ? null : after(queue, state.track?.id)
    if (following) play(following)
    else set({status: "ended"})
  })
  audio.addEventListener("error", () => {
    // Clearing the source raises an error too, and rooms retry by themselves.
    if (state.track && !isRoom() && audio.getAttribute("src")) set({status: "failed"})
  })

  return {
    state,
    play,
    pause,
    toggle,
    seek,
    skip,
    speed,
    catchUp,
    resume,
    beat,
    wrapUp,
    close,
    next,
    previous,
    report,
    upNext: () => after(queue, state.track?.id),
    // Where recordings were left, as told by the server, on any device.
    remember(positions) {
      for (const [id, seconds] of Object.entries(positions)) if (!left.has(id)) left.set(id, seconds)
    },
    leftAt: id => left.get(id) ?? 0,
    // Puts back what was playing before a reload, without starting it.
    restore() {
      const saved = restorable(store?.get(), now())
      if (!saved || state.track) return
      load(saved.track, saved.position)
      set({status: "paused"})
    },
    on(event, fn) {
      ;(listeners[event] ??= new Set()).add(fn)
      return () => listeners[event].delete(fn)
    },
  }
}
