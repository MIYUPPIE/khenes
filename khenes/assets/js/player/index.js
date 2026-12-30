// The page's one player (see engine.mjs), wired to this browser.
import {prefs} from "../ui/prefs.mjs"
import {createPlayer} from "./engine.mjs"
import {createStream} from "./stream.mjs"

const KEY = "khenes:playing"
const store = {
  get() {
    try {
      return JSON.parse(localStorage.getItem(KEY))
    } catch {
      return null
    }
  },
  set(value) {
    try {
      value ? localStorage.setItem(KEY, JSON.stringify(value)) : localStorage.removeItem(KEY)
    } catch {}
  },
}

export const audio = new Audio()

export const player = createPlayer({
  audio,
  store,
  stream: createStream(),
  session: navigator.mediaSession,
  rate: prefs.get("rate"),
})

player.on("rate", rate => prefs.set("rate", rate))
player.on("track", ({track}) => {
  if (!navigator.mediaSession) return
  navigator.mediaSession.metadata = track && new MediaMetadata({
    title: track.title,
    artist: track.by,
    album: "Khenes",
    artwork: [{src: track.art || "/images/icons/icon-512.png"}],
  })
})

// Leaving the site is the last chance to say where someone stopped.
window.addEventListener("pagehide", () => player.report())
