// Keyboard shortcuts, for people who read their feed from a desk. "?" lists
// them (the list itself is in layouts.ex).
import {broadcast} from "../broadcast/session.js"
import {player} from "../player/index.js"

const cards = () => [...document.querySelectorAll("[data-card]")]
const top = 80 // below the masthead

// The card being read: the last one whose top has reached the masthead.
function current() {
  const all = cards()
  const at = all.findLastIndex(card => card.getBoundingClientRect().top <= top + 8)
  return {all, at}
}

function turn(by) {
  const {all, at} = current()
  const next = all[Math.max(0, Math.min(all.length - 1, at + by))]
  if (!next) return
  window.scrollTo({top: next.getBoundingClientRect().top + scrollY - top})
  next.focus({preventScroll: true})
}

function press(selector) {
  const {all, at} = current()
  const focused = document.activeElement?.closest("[data-card]")
  const card = focused ?? all[Math.max(0, at)] ?? document
  card.querySelector(selector)?.click()
}

const visit = name => document.querySelector(`[data-go="${name}"]`)?.click()

const actions = {
  j: () => turn(1),
  k: () => turn(-1),
  l: () => press("[data-flip][phx-value-kind=heart]"),
  t: () => press("[data-flip][phx-value-kind=torch]"),
  c: () => press("[data-comments]"),
  s: () => press("[data-share]"),
  n: () => document.querySelector("[data-compose]")?.click(),
  " ": () => (player.state.track ? player.toggle() : press("[data-play]")),
  ArrowLeft: () => player.skip(-15),
  ArrowRight: () => player.skip(15),
  m: () => broadcast.status === "on" && broadcast.mute(),
  "?": () => document.querySelector("[data-dialog-open=shortcuts]")?.click(),
}
const places = {f: "feed", l: "live", n: "alerts", p: "profile", g: "studio"}

let going = 0
document.addEventListener("keydown", e => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return
  const typing = e.target.closest?.("input, textarea, select, [contenteditable]")
  const busy = document.querySelector("dialog[open]")
  if (typing || busy) return
  // Space and arrows keep their own meaning on a control that is focused.
  if (e.target.closest?.("button, a, summary, [role=slider]") && /^( |Arrow)/.test(e.key)) return

  if (e.key === "g" && Date.now() - going > 1000) return (going = Date.now())
  const place = Date.now() - going < 1000 && places[e.key]
  going = 0
  if (place) return visit(place)

  const action = actions[e.key]
  if (!action) return
  if (/^Arrow/.test(e.key) && !player.state.track) return
  e.preventDefault()
  action()
})
