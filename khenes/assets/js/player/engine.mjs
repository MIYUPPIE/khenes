// The one player. A single audio element outlives every page (LiveView swaps
// the page around it), so what someone chose to hear keeps playing while they
// read, scroll and move about.
//
// It knows nothing about the page: `ui.mjs` paints it and `hooks/dock.js` talks
// to the server. Everything it needs from the browser is passed in, which is
// how engine.test.mjs runs it without one.
import {after, before, listened, nearEnd, nextRate, restorable} from "./queue.mjs"

const REPORT_EVERY = 10 // seconds of listening between reports
const BEHIND = 12 // seconds behind the broadcast before it is worth saying

export function createPlayer({audio, stream, store, session, rate = 1, now = Date.now}) {
  const state = {
    track: null,
    status: "idle", // idle, loading, playing, paused, ended, failed
    position: 0,
    duration: 0,
    rate,
    auto: false, // started by scrolling to it, not by a person
    behind: 0,
    over: false, // a room that has ended, playing its last words
  }
  const listeners = {}
  const left = new Map() // recording id -> where it was left, in seconds
  let queue = []
  let seen = 0 // playhead at the last look
  let heard = 0 // seconds heard since the last report
  let startAt = 0 // where to begin once the browser knows the length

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
    startAt = track.kind === "room" ? 0 : (from ?? left.get(track.id) ?? track.position ?? 0)
    seen = startAt
    set({track, status: "loading", position: startAt, duration: track.duration || 0, behind: 0, auto: false, over: false})
    emit("track", state)

    if (track.kind === "room") {
      // Empty the element first, or it would play on with the last recording
      // while the broadcast is being fetched.
      empty()
      stream.attach(audio, track.src, {
        onReady: () => state.status === "loading" && start(),
        onFail: () => set({status: "failed"}),
      })
    } else {
      audio.src = track.src
    }
    rated()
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
    else if (isRoom() && state.status === "paused") toNow()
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

  function pause() {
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
    if (["playing", "loading"].includes(state.status)) set({over: true})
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
  audio.addEventListener("playing", () => set({status: "playing"}))
  audio.addEventListener("waiting", () => state.status === "playing" && set({status: "loading"}))
  audio.addEventListener("pause", () => {
    if (!state.track || audio.ended || state.status === "failed") return
    if (state.over) return close()
    set({status: "paused"})
    report()
    // Do not spend someone's data on a room they are not hearing.
    if (isRoom()) stream.rest()
  })
  audio.addEventListener("timeupdate", () => {
    // Before the browser reaches the starting point it reports zero.
    if (!state.track || startAt > 0) return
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

  // Lock screen, headphones and media keys.
  for (const [action, handle] of Object.entries({
    play: () => play(),
    pause,
    stop: close,
    seekbackward: () => skip(-15),
    seekforward: () => skip(15),
    seekto: ({seekTime}) => seek(seekTime),
    previoustrack: previous,
    nexttrack: next,
  })) {
    try {
      session?.setActionHandler(action, handle)
    } catch {} // an action this browser does not know
  }

  return {
    state,
    play,
    pause,
    toggle,
    seek,
    skip,
    speed,
    catchUp,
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
