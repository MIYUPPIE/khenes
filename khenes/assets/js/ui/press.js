// Answers to a press that should not wait for the server: hearts and torches,
// clings, menus, sharing, and double-tapping a photo. The server has the last
// word; its next update replaces whatever was guessed here.
import {calm, pop, roll} from "./motion.mjs"
import {toast} from "./toasts.js"

const signedIn = () => document.body.dataset.signedIn === "true"
const pressed = el => el.getAttribute("aria-pressed") === "true"

// ── Reactions and clings ─────────────────────────────────────────────

function flip(button) {
  const on = !pressed(button)
  button.setAttribute("aria-pressed", String(on))
  const count = button.querySelector("[data-count]")
  if (count) {
    count.textContent = Math.max(0, Number(count.textContent) + (on ? 1 : -1)) || ""
    roll(count, on)
  }
  if (on) {
    pop(button.querySelector("[data-icon]") ?? button)
    navigator.vibrate?.(12)
  }
}

document.addEventListener("click", e => {
  const button = e.target.closest("[data-flip]")
  if (button && signedIn()) flip(button)
}, true)

// Counts other people change roll into place. Called by LiveView before it
// updates an element (app.js).
export function beforeUpdate(from, to) {
  if (from.dataset?.count === undefined || from.textContent === to.textContent) return
  const up = Number(to.textContent) > Number(from.textContent)
  queueMicrotask(() => roll(from, up))
}

// Double-tap a photo to heart it, never to take the heart back.
let lastTap = {time: 0}
document.addEventListener("click", e => {
  const photo = e.target.closest("[data-double-tap]")
  if (!photo) return
  const double = lastTap.photo === photo && e.timeStamp - lastTap.time < 350
  lastTap = {photo, time: e.timeStamp}
  if (!double) return
  lastTap = {time: 0}
  const heart = document.querySelector(photo.dataset.doubleTap)
  if (heart && !pressed(heart)) heart.click()
  else if (heart) pop(heart.querySelector("[data-icon]"))
})

// ── Menus ────────────────────────────────────────────────────────────
// A menu is a <details data-menu>, so it opens without any script and works
// from the keyboard. This closes it again.

const closeMenus = except => {
  for (const menu of document.querySelectorAll("details[data-menu][open]")) {
    if (menu !== except) menu.open = false
  }
}
document.addEventListener("click", e => {
  const menu = e.target.closest("details[data-menu]")
  closeMenus(menu)
  if (menu && e.target.closest("[data-menu-close]")) menu.open = false
})
document.addEventListener("keydown", e => {
  if (e.key !== "Escape") return
  const open = document.querySelector("details[data-menu][open]")
  if (open) {
    open.open = false
    open.querySelector("summary").focus()
  }
})

// ── Sharing ──────────────────────────────────────────────────────────

document.addEventListener("click", async e => {
  const button = e.target.closest("[data-share]")
  if (!button) return
  const url = new URL(button.dataset.share, location.origin).href
  const title = button.dataset.shareTitle

  // The system sheet is what people expect on a phone; on a desk, a copied
  // link is quicker.
  if (navigator.share && matchMedia("(pointer: coarse)").matches) {
    return navigator.share({title, url}).catch(() => {})
  }
  try {
    await navigator.clipboard.writeText(url)
    toast({text: "Link copied", icon: "hero-link"})
  } catch {
    toast({text: url, icon: "hero-link", stay: 15000})
  }
})

// ── Back to the top ──────────────────────────────────────────────────

document.addEventListener("click", e => {
  if (e.target.closest("[data-to-top]")) scrollTo({top: 0, behavior: calm() ? "auto" : "smooth"})
})

// ── Sliders ──────────────────────────────────────────────────────────
// The number beside a slider follows the thumb; the server hears where it
// stopped.
document.addEventListener("input", e => {
  if (!e.target.matches("[type=range][data-places]")) return
  const {places, unit} = e.target.dataset
  const shown = e.target.closest("label").querySelector("output")
  shown.textContent = Number(e.target.value).toFixed(places) + unit
})

// ── Forms the server has finished with ───────────────────────────────

window.addEventListener("phx:reset", ({detail}) => document.getElementById(detail.id)?.reset())

// Enter sends a comment or a message; on a longer text, with Ctrl or Cmd.
document.addEventListener("keydown", e => {
  if (e.key === "Enter" && (e.metaKey || e.ctrlKey) && e.target.matches("textarea")) {
    e.preventDefault()
    e.target.form?.requestSubmit()
  }
})
