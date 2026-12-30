// What this tab's broadcast shows and answers to outside the studio's own panel:
// every mute button on the page, and whether it is muted or has lost its line.
import {broadcast} from "./session.js"

function paint() {
  const on = broadcast.status === "on"
  document.documentElement.toggleAttribute("data-muted", on && broadcast.muted)
  document.documentElement.toggleAttribute("data-lost", on && broadcast.lost)
  for (const button of document.querySelectorAll("[data-mute]")) {
    button.hidden = !on
    button.setAttribute("aria-pressed", String(broadcast.muted))
  }
}

broadcast.on(paint)
document.addEventListener("phx:update", paint)
window.addEventListener("phx:page-loading-stop", paint)

document.addEventListener("click", e => e.target.closest("[data-mute]") && broadcast.mute())

// The host pressed End: the microphone closes at once, and its last second goes
// out while the server winds the room down.
window.addEventListener("khenes:off-air", () => broadcast.stop())
