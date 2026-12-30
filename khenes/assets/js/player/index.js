// The page's one player (see engine.mjs), wired to this browser.
import {broadcast} from "../broadcast/session.js"
import {prefs} from "../ui/prefs.mjs"
import {createPlayer} from "./engine.mjs"
import {lockscreen} from "./lockscreen.mjs"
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

// The tone is needed most when there is no connection to fetch it with, so it is
// kept from the moment someone enters a room.
const TONE = "/audio/waiting.m4a"
let tone = null
const keepTone = () => {
  tone ??= fetch(TONE)
    .then(response => (response.ok ? response.blob() : Promise.reject(response.status)))
    .then(blob => (toneUrl = URL.createObjectURL(blob)))
    .catch(() => (tone = null))
}
let toneUrl = TONE

export const player = createPlayer({
  audio,
  store,
  stream: createStream(),
  rate: prefs.get("rate"),
  tone: () => toneUrl,
  locked: () => document.hidden,
})

player.on("rate", rate => prefs.set("rate", rate))
player.on("track", ({track}) => track?.kind === "room" && keepTone())
setInterval(() => player.beat(), 1000)

const screen = lockscreen({
  player,
  session: navigator.mediaSession,
  audioSession: navigator.audioSession,
  Metadata: window.MediaMetadata,
  speaking: () => broadcast.status !== "off",
})
broadcast.on(() => screen.kind())

// For looking in from outside (scripts/browser/listening.mjs), next to LiveView's
// own window.liveSocket. `phone` presses a button of the lock screen.
window.khenes = {player, audio, phone: screen.press}

// Leaving the site is the last chance to say where someone stopped.
window.addEventListener("pagehide", () => player.report())
