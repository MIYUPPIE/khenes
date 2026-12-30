// A phone that locks itself takes the microphone with it, and the room goes
// silent. While the host is on the air the screen stays on, as it does for a film.
import {broadcast} from "./session.js"

let lock = null

async function keep() {
  const wanted = broadcast.status === "on"
  if (!wanted) {
    lock?.release()
    lock = null
  } else if (!lock && !document.hidden) {
    try {
      const mine = (lock = await navigator.wakeLock.request("screen"))
      // The phone lets go of it when the page is left. It is asked again on return.
      mine.addEventListener("release", () => lock === mine && (lock = null))
    } catch {} // a battery that is nearly empty may say no
  }
}

if ("wakeLock" in navigator) {
  broadcast.on(keep)
  document.addEventListener("visibilitychange", keep)
}
