import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import {hooks as colocated} from "phoenix-colocated/khenes"
import "./broadcast/awake.js"
import "./broadcast/controls.js"
import {broadcast} from "./broadcast/session.js"
import {hooks, lengthOf} from "./hooks/index.js"
import {player} from "./player/index.js"
import "./push/index.js"
import {calm} from "./ui/motion.mjs"
import {prefs} from "./ui/prefs.mjs"
import {beforeUpdate} from "./ui/press.js"
import "./ui/carousel.js"
import "./ui/dialog.js"
import "./ui/keys.js"
import "./ui/moments.js"
import {steady} from "./ui/steady.mjs"
import {visit} from "./ui/visit.js"

// ── Moving between pages ─────────────────────────────────────────────
// LiveView swaps the page; the browser crossfades it and slides the mark under
// the current section (::view-transition rules in app.css). Browsers without
// view transitions just swap.

let leaving = false
let back = false

window.addEventListener("phx:page-loading-start", ({detail}) => {
  topbar.show(300)
  leaving = detail?.kind === "redirect"
})
window.addEventListener("phx:page-loading-stop", () => {
  topbar.hide()
  leaving = false
})
// Going back restores the length of a list of posts; following a link to it
// starts at the top.
window.addEventListener("phx:navigate", ({detail}) => (back = Boolean(detail.pop)))

const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  // What a page needs to come back as it was, also after a lost connection:
  // how many posts it showed, and the form someone had open.
  params: view => ({
    _csrf_token: document.querySelector("meta[name='csrf-token']").content,
    posts: view?.querySelector("[phx-hook=Feed]")?.childElementCount || (back ? lengthOf(location.pathname) : 0),
    composing: view?.querySelector("[data-composing]")?.dataset.composing,
    time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
  }),
  hooks: {...colocated, ...hooks},
  dom: {
    onBeforeElUpdated(from, to) {
      beforeUpdate(from, to)
      // Open menus and dialogs stay open while the page updates.
      if (from.matches?.("details, dialog") && from.open) to.open = true
      return true
    },
    onDocumentPatch(start) {
      if (!leaving || calm() || !document.startViewTransition) return start()
      leaving = false
      document.startViewTransition(start)
    },
  },
})

topbar.config({barColors: {0: "#ed1f24"}, shadowBlur: 0})
steady(liveSocket, () => broadcast.status === "on" || ["playing", "loading"].includes(player.state.status))
liveSocket.connect()
window.liveSocket = liveSocket

// ── Choices kept in this browser ─────────────────────────────────────

function applyTheme(theme) {
  document.documentElement.setAttribute("data-theme", theme)
  localStorage.setItem("theme", theme)
  document.querySelector('meta[name="theme-color"]')
    ?.setAttribute("content", theme === "khenes-light" ? "#fbfaf8" : "#121110")
}

document.addEventListener("click", e => {
  if (!e.target.closest("[data-theme-toggle]")) return
  const dark = document.documentElement.getAttribute("data-theme") === "khenes"
  applyTheme(dark ? "khenes-light" : "khenes")
})

// The switch lives in a menu that is drawn again on every page.
const showPrefs = () => {
  for (const box of document.querySelectorAll("[data-pref]")) box.checked = Boolean(prefs.get(box.dataset.pref))
}
document.addEventListener("change", e => {
  if (e.target.matches("[data-pref]")) prefs.set(e.target.dataset.pref, e.target.checked)
})
window.addEventListener("phx:page-loading-stop", showPrefs)
document.addEventListener("phx:update", showPrefs)
showPrefs()

// Shows what arrives while no page is open, and opens the app without a
// connection. Pressing a message brings people here, not to a new page.
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/sw.js", {updateViaCache: "none"})
  navigator.serviceWorker.addEventListener("message", ({data}) => data?.go && visit(data.go))
}

if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    reloader.enableServerLogs()
    // Hold "c" and click to open the caller of a component in $PLUG_EDITOR,
    // "d" for its definition.
    let held
    window.addEventListener("keydown", e => (held = e.key))
    window.addEventListener("keyup", () => (held = null))
    window.addEventListener("click", e => {
      if (held !== "c" && held !== "d") return
      e.preventDefault()
      e.stopImmediatePropagation()
      held === "c" ? reloader.openEditorAtCaller(e.target) : reloader.openEditorAtDef(e.target)
    }, true)
    window.liveReloader = reloader
  })
}
