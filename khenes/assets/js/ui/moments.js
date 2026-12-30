// Puts every [data-moment] on the page on the reader's own clock, and keeps the
// ones that count down moving. See moment.mjs.
import {local, say} from "./moment.mjs"

function paint(only = "[data-moment]") {
  const now = new Date()
  for (const el of document.querySelectorAll(only)) {
    const text = say(el.dataset.moment, new Date(el.dateTime), now)
    if (el.textContent !== text) el.textContent = text
    if (el.dataset.moment === "full") el.title = new Date(el.dateTime).toLocaleString()
  }
  // Nobody can plan yesterday.
  for (const field of document.querySelectorAll("[data-not-before-now]")) field.min = local(now)
}

paint()
document.addEventListener("phx:update", () => paint())
window.addEventListener("phx:page-loading-stop", () => paint())
document.addEventListener("visibilitychange", () => document.hidden || paint())
setInterval(() => document.hidden || paint('[data-moment="until"]'), 1000)
// "Today" is over at some point.
setInterval(() => document.hidden || paint(), 60_000)
