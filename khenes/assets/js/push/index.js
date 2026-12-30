// Being told things while Khenes is closed: whether this browser can, asking for
// it, and the "Remind me" buttons. The server's side is Khenes.Push, what arrives
// is shown by priv/static/sw.js.
//
// <html data-push> says how it stands, and app.css shows the words that fit
// (.push-on, .push-off, ...):
//
//   on, off        it can, and does or does not
//   install        an iPhone, which can once Khenes is on the Home Screen
//   denied         they said no; only the browser's settings can change that
//   unsupported    it cannot
import {installed, iphone} from "../ui/install.js"
import {toast} from "../ui/toasts.js"
import {bytes, sameKey} from "./keys.mjs"

const root = document.documentElement
const capable = "serviceWorker" in navigator && "PushManager" in window && "Notification" in window
const key = () => document.querySelector("meta[name='push-key']").content

let server = null // the dock's line: (event, payload) => reply

const manager = async () => (await navigator.serviceWorker.ready).pushManager
const current = async () => (capable ? (await manager()).getSubscription() : null)

async function look() {
  root.dataset.push = !capable
    ? iphone() && !installed() ? "install" : "unsupported"
    : Notification.permission === "denied" ? "denied"
    : Notification.permission === "granted" && (await current()) ? "on"
    : "off"
  return root.dataset.push
}

async function subscribe() {
  const push = await manager()
  const old = await push.getSubscription()
  if (old && sameKey(old.options.applicationServerKey, bytes(key()))) return old
  // The server has another key than when this was made: it would never arrive.
  await old?.unsubscribe()
  return push.subscribe({userVisibleOnly: true, applicationServerKey: bytes(key())})
}

// Has to be called from a press, or browsers will not ask.
async function turnOn() {
  if (!capable) return null
  if ((await Notification.requestPermission()) !== "granted") return look().then(() => null)
  try {
    const subscription = await subscribe()
    const reply = await server?.("push_on", {subscription})
    if (!reply?.ok) {
      await subscription.unsubscribe()
      throw new Error("the server did not take it")
    }
    await look()
    return subscription
  } catch (error) {
    console.warn("This browser would not subscribe.", error)
    await look()
    toast({text: "That didn't work on this device. Try again in a moment.", icon: "hero-exclamation-circle"})
    return null
  }
}

async function turnOff() {
  const subscription = await current()
  if (!subscription) return look()
  await server?.("push_off", {endpoint: subscription.endpoint})
  await subscription.unsubscribe()
  look()
}

// The dock calls this whenever it has a connection. Telling the server again each
// time is what gives the browser to whoever is signed in now.
export async function connected(send) {
  server = send
  if ((await look()) !== "on") return
  try {
    await send("push_on", {subscription: await subscribe()})
  } catch {} // offline, or the push service is; the next visit does it
}

// The first time, a browser maker can take ten seconds to answer.
async function busy(button, work) {
  if (button.disabled) return
  button.disabled = true
  try {
    return await work()
  } finally {
    button.disabled = false
  }
}

document.addEventListener("click", e => {
  const [on, off] = ["[data-push-on]", "[data-push-off]"].map(which => e.target.closest(which))
  if (on) busy(on, turnOn)
  if (off) busy(off, turnOff)
})

// ── Remind me ────────────────────────────────────────────────────────

// What a visitor asked for is known by their browser alone.
const KEY = "khenes:reminders"
const asked = () => {
  try {
    return new Set(JSON.parse(localStorage.getItem(KEY)) ?? [])
  } catch {
    return new Set()
  }
}
const remember = (id, on) => {
  const all = asked()
  on ? all.add(id) : all.delete(id)
  try {
    localStorage.setItem(KEY, JSON.stringify([...all].slice(-50)))
  } catch {}
}

const paint = () => {
  const buttons = document.querySelectorAll("[data-remind]:not([data-flip])")
  if (!buttons.length) return
  const all = asked()
  for (const button of buttons) button.setAttribute("aria-pressed", String(all.has(button.dataset.remind)))
}
document.addEventListener("phx:update", paint)
window.addEventListener("phx:page-loading-stop", paint)
paint()

function otherWays(id) {
  if (root.dataset.push === "install") return document.getElementById("install-ios")?.showModal()
  document.querySelector("[data-calendar]").href = `/gatherings/${id}/calendar.ics`
  document.getElementById("no-push")?.showModal()
}

document.addEventListener("click", async e => {
  const button = e.target.closest("[data-remind]")
  if (!button) return
  const id = button.dataset.remind
  if (button.hasAttribute("data-flip")) return member(button.getAttribute("aria-pressed") === "true")
  busy(button, () => visitor(id, button.getAttribute("aria-pressed") !== "true"))
})

async function visitor(id, on) {
  if (on && !["on", "off"].includes(root.dataset.push)) return otherWays(id)
  const subscription = on ? await turnOn() : await current()
  if (!subscription) return root.dataset.push === "denied" ? otherWays(id) : undefined
  const reply = await server?.("remind_here", {id, on, subscription})
  if (!reply?.ok) return toast({text: "That didn't work. Try again in a moment.", icon: "hero-exclamation-circle"})
  remember(id, on)
  paint()
  if (on) toast({text: "You'll hear from us 15 minutes before, and when it starts.", icon: "hero-bell"})
}

// The reminder itself is set already; this is about whether it reaches them with
// Khenes closed.
async function member(on) {
  if (!on) return
  if (root.dataset.push === "off" && Notification.permission === "default") await turnOn()
  else if (root.dataset.push === "install") {
    toast({
      text: "Reminder set. Put Khenes on your Home Screen to get it when Khenes is closed.",
      icon: "hero-bell", action: "How", stay: 12_000,
      onAction: () => document.getElementById("install-ios")?.showModal(),
    })
  }
}

look()
