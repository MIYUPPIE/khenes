// Connects the player to whatever is on the page, by attribute:
//
//   [data-track='{json}']   something playable; gets data-state while it plays
//     [data-play]           its button
//     [data-scrub]          its waveform or progress line; drag or arrow keys
//     [data-time]           elapsed time (data-idle holds what it says otherwise)
//     [data-left]           time remaining
//     [data-rate]           speed button
//     data-from=0..1        on the track: how far they had got before
//   [data-playlist]         tracks inside it play one after another
//   [data-autoplay]         a track that may start when it scrolls into view
//   [data-transcript=id]    lines with data-at (seconds) that follow along
//
// Everything is looked up when it is needed and repainted after LiveView
// patches, so no element has to be registered or cleaned up.
import {prefs} from "../ui/prefs.mjs"
import {player} from "./index.js"
import {clock} from "./queue.mjs"

const {state} = player
const trackOf = el => {
  const host = el.closest("[data-track]")
  return host && JSON.parse(host.dataset.track)
}
const listAround = el => {
  const list = el.closest("[data-playlist]")
  return list && [...list.querySelectorAll("[data-track]")].map(trackOf).filter(t => t.kind === "post")
}

// ── Painting ─────────────────────────────────────────────────────────

let shown = [] // the current track's elements, so a tick touches nothing else

function paint() {
  shown = []
  for (const el of document.querySelectorAll("[data-track]")) {
    const mine = state.track && el.dataset.trackId === state.track.id
    const status = mine ? state.status : "idle"
    if (el.dataset.state !== status) el.dataset.state = status
    // Why it is the tone that plays (engine.mjs).
    if (mine && state.hold) el.dataset.hold = state.hold
    else delete el.dataset.hold
    el.querySelector("[data-play]")?.setAttribute("aria-pressed", String(["playing", "loading"].includes(status)))
    if (mine) shown.push(el)
    else reset(el)
  }
  tick()
}

function reset(el) {
  if (!el.dataset.touched) return
  delete el.dataset.touched
  // Back to where they stopped the last time, if the page says.
  if (el.dataset.from) el.style.setProperty("--at", el.dataset.from)
  else el.style.removeProperty("--at")
  const time = el.querySelector("[data-time]")
  if (time) time.textContent = time.dataset.idle ?? ""
}

function tick() {
  const {position, duration, rate, status, behind} = state
  for (const el of shown) {
    el.toggleAttribute("data-behind", behind > 0)
    if (el.dataset.dragging) continue
    el.dataset.touched = "1"
    show(el, position, duration)
    const time = el.querySelector("[data-time]")
    if (time && status === "loading") time.textContent = "Loading"
    if (time && status === "failed") time.textContent = "Can't play this"
    const speed = el.querySelector("[data-rate]")
    if (speed) speed.textContent = `${rate}×`
  }
  follow()
}

function show(el, position, duration) {
  const text = clock(position)
  el.style.setProperty("--at", duration ? Math.min(1, position / duration).toFixed(4) : 0)
  const time = el.querySelector("[data-time]")
  if (time && time.textContent !== text) time.textContent = text
  const left = el.querySelector("[data-left]")
  if (left) left.textContent = duration ? `-${clock(duration - position)}` : ""
  const scrub = el.querySelector("[data-scrub]")
  if (scrub) {
    scrub.setAttribute("aria-valuenow", Math.floor(position))
    scrub.setAttribute("aria-valuemax", Math.floor(duration))
    scrub.setAttribute("aria-valuetext", `${text} of ${clock(duration)}`)
  }
}

player.on("change", paint)
player.on("time", tick)
document.addEventListener("phx:update", () => (paint(), watch()))

// ── Pressing ─────────────────────────────────────────────────────────

let quiet = false // someone stopped a recording that started by itself

document.addEventListener("click", e => {
  const button = e.target.closest("[data-play]")
  if (button) {
    e.preventDefault()
    if (state.auto && trackOf(button).id === state.track?.id) quiet = true
    return player.toggle(trackOf(button), {list: listAround(button) ?? undefined})
  }
  if (e.target.closest("[data-rate]")) return player.speed()
  if (e.target.closest("[data-catch-up]")) return player.catchUp()
  const skip = e.target.closest("[data-skip]")
  if (skip) return player.skip(Number(skip.dataset.skip))

  const line = e.target.closest("[data-at]")
  if (line) {
    const host = document.querySelector(`[data-track-id="${line.closest("[data-transcript]").dataset.transcript}"]`)
    if (host) player.play(trackOf(host), {from: Number(line.dataset.at)})
  }
})

// Dragging along a waveform shows where you would land and goes there on
// release. Dragging down the page still scrolls it (touch-action in app.css).
document.addEventListener("pointerdown", e => {
  const scrub = e.target.closest("[data-scrub]")
  if (!scrub || e.button > 0) return
  const host = scrub.closest("[data-track]")
  const track = trackOf(scrub)
  const length = track.id === state.track?.id ? state.duration : track.duration
  if (!length) return

  const box = scrub.getBoundingClientRect()
  const at = event => Math.min(1, Math.max(0, (event.clientX - box.left) / box.width)) * length
  const drag = event => show(host, at(event), length)
  const stop = () => {
    delete host.dataset.dragging
    scrub.removeEventListener("pointermove", drag)
    scrub.removeEventListener("pointerup", drop)
    scrub.removeEventListener("pointercancel", cancel)
  }
  const drop = event => {
    stop()
    if (track.id === state.track?.id) player.seek(at(event))
    else player.play(track, {from: at(event), list: listAround(host) ?? undefined})
  }
  const cancel = () => {
    stop()
    host.dataset.touched = "1"
    paint()
  }

  host.dataset.dragging = "1"
  scrub.setPointerCapture(e.pointerId)
  scrub.addEventListener("pointermove", drag)
  scrub.addEventListener("pointerup", drop)
  scrub.addEventListener("pointercancel", cancel)
  drag(e)
})

document.addEventListener("keydown", e => {
  if (!e.target.matches?.("[data-scrub]")) return
  const step = {ArrowLeft: -5, ArrowDown: -5, ArrowRight: 5, ArrowUp: 5}[e.key]
  if (!step || trackOf(e.target).id !== state.track?.id) return
  e.preventDefault()
  player.skip(step)
})

// ── Starting on its own ──────────────────────────────────────────────
// Only when it is switched on, nothing the person chose is waiting in the
// dock, and they are not saving data. It stops when it leaves the screen.

let blocked = () => false
export const blockAutoplay = when => (blocked = when)

const mayStart = () =>
  prefs.get("autoplay") && !quiet && !blocked() && !navigator.connection?.saveData &&
  (!state.track || state.auto)

const seen = new WeakSet()
const inView = new IntersectionObserver(entries => {
  for (const {target, intersectionRatio, isIntersecting} of entries) {
    if (!target.isConnected) continue
    const track = trackOf(target)
    const current = track.id === state.track?.id
    if (isIntersecting && intersectionRatio >= 0.6) {
      if (!current && mayStart()) player.play(track, {auto: true, list: listAround(target) ?? undefined})
    } else if (current && state.auto) {
      player.close()
    }
  }
}, {threshold: [0, 0.6]})

function watch() {
  for (const el of document.querySelectorAll("[data-autoplay]")) {
    if (seen.has(el)) continue
    seen.add(el)
    inView.observe(el)
  }
}

// ── Transcript ───────────────────────────────────────────────────────

let handScrolled = 0
document.addEventListener("wheel", e => e.target.closest?.("[data-transcript]") && (handScrolled = Date.now()), {passive: true})
document.addEventListener("touchmove", e => e.target.closest?.("[data-transcript]") && (handScrolled = Date.now()), {passive: true})

function follow() {
  const box = state.track && document.querySelector(`[data-transcript="${state.track.id}"]`)
  if (!box) return
  let line = null
  for (const each of box.querySelectorAll("[data-at]")) {
    if (Number(each.dataset.at) > state.position + 0.15) break
    line = each
  }
  const before = box.querySelector("[aria-current]")
  if (before === line) return
  before?.removeAttribute("aria-current")
  if (!line) return
  line.setAttribute("aria-current", "true")
  if (Date.now() - handScrolled > 5000) {
    box.scrollTo({top: line.offsetTop - box.clientHeight / 3, behavior: "smooth"})
  }
}

// ── Moving between pages ─────────────────────────────────────────────

window.addEventListener("phx:page-loading-stop", () => {
  paint()
  watch()
  // A recording that started itself belongs to the card that started it.
  if (state.auto && !shown.length) player.close()
})
