// The studio's microphone panel over the tab's one broadcast
// (broadcast/session.js): check your sound, go live, mute. The page can go away
// and come back while the broadcast runs; this just shows it again.
import {advice, peakHold} from "../audio/advice.mjs"
import {broadcast} from "../broadcast/session.js"
import {player} from "../player/index.js"
import {paintLevel} from "../ui/level.js"

const SAMPLE_SECONDS = 5

export const BrowserBroadcast = {
  mounted() {
    const part = role => this.el.querySelector(`[data-role="${role}"]`)
    this.parts = Object.fromEntries(
      ["advice", "check", "desk", "device-select", "devices", "elsewhere", "error", "level", "sample", "start",
        "start-label", "unsupported"].map(role => [role, part(role)]),
    )
    const {check, sample, start} = this.parts
    const devices = this.parts["device-select"]
    this.loudest = peakHold()

    check.addEventListener("click", () => broadcast.check())
    sample.addEventListener("click", () => this.hearYourself())
    start.addEventListener("click", () => {
      player.pause()
      this.stopSample?.()
      const {gatheringId: id, token, title} = this.el.dataset
      broadcast.start({id, token, title, href: location.pathname})
    })
    devices.addEventListener("change", () => broadcast.use(devices.value))

    this.off = broadcast.on(() => this.show())
    this.list = () => this.listDevices()
    navigator.mediaDevices?.addEventListener?.("devicechange", this.list)
    this.stopMeter = paintLevel(this.parts.level, () => (broadcast.muted ? 0 : broadcast.level()))
    this.timer = setInterval(() => this.advise(), 250)

    this.parts.unsupported.hidden = broadcast.supported
    this.show()
    this.list()
    // Someone who has allowed the microphone before sees their level at once.
    // Not when an encoder is already carrying the room.
    if (broadcast.supported && !this.el.dataset.live) {
      broadcast.allowed().then(state => state === "granted" && this.el.isConnected && broadcast.check())
    }
  },

  updated() {
    // An encoder took over: this microphone is not needed.
    if (this.el.dataset.live && broadcast.status === "checking") broadcast.endCheck()
    broadcast.rename(this.el.dataset.gatheringId, this.el.dataset.title)
    this.show()
  },

  destroyed() {
    this.off()
    this.stopMeter()
    this.stopSample?.()
    clearInterval(this.timer)
    navigator.mediaDevices?.removeEventListener?.("devicechange", this.list)
    broadcast.endCheck()
  },

  show() {
    const {status, error, supported} = broadcast
    const {check, sample, start, desk, elsewhere, devices} = this.parts
    const open = ["checking", "starting", "on"].includes(status)
    const sending = ["starting", "on"].includes(status)
    if (sending) this.sent = true
    // This tab has stopped, and the room is still hearing its last words.
    this.closing = Boolean(this.sent && this.el.dataset.live && !sending && !error)
    // On the air, but not from this tab.
    const away = Boolean(this.el.dataset.live) && !sending && !this.closing
    desk.hidden = away
    devices.hidden = away || this.closing || !supported
    elsewhere.hidden = !away
    check.hidden = open || this.closing || !supported
    check.disabled = status === "opening"
    sample.hidden = status !== "checking"
    start.hidden = status === "on" || this.closing
    start.disabled = !supported || status === "starting"
    this.parts["start-label"].textContent = status === "starting" ? "Going live" : "Go live"
    this.parts.error.textContent = error ?? ""
    this.parts.error.hidden = !error
    // Names appear once the microphone has been allowed.
    if (open !== this.wasOpen) this.list()
    this.wasOpen = open
    this.advise()
  },

  advise() {
    if (this.sampling) return
    const {status, muted, lost} = broadcast
    const {advice: line} = this.parts
    let said = {level: "", text: "Check your sound first. Nobody hears it but you."}
    // A microphone that was allowed before opens at once, with nothing to ask.
    if (status !== "opening") this.asked = null
    else if (Date.now() - (this.asked ??= Date.now()) > 500) {
      said = {level: "", text: "Your browser is asking for the microphone."}
    }
    if (this.closing) said = {level: "", text: "That's it. Your last words are still on their way to the room."}
    else if (lost) said = {level: "silent", text: "Your connection dropped. Keep talking, it is sent when you're back."}
    else if (broadcast.asleep()) said = {level: "", text: "Press anywhere to start listening to your microphone."}
    else if (muted) said = {level: "silent", text: "You're muted. The room hears silence."}
    else if (["checking", "starting", "on"].includes(status)) said = advice(this.loudest(broadcast.level(), Date.now()))
    if (line.textContent !== said.text) line.textContent = said.text
    line.dataset.level = said.level
  },

  // Record a few seconds the way the room would hear them, and play them back.
  async hearYourself() {
    const {advice: line, sample} = this.parts
    const sound = new Audio()
    let left = SAMPLE_SECONDS
    const say = text => (line.textContent = text)
    const count = setInterval(() => --left > 0 && say(`Recording. ${left}`), 1000)
    const finish = () => {
      clearInterval(count)
      sound.pause()
      if (sound.src) URL.revokeObjectURL(sound.src)
      this.sampling = false
      this.stopSample = null
      sample.disabled = false
      this.advise()
    }
    this.sampling = true
    this.stopSample = finish
    sample.disabled = true
    line.dataset.level = ""
    say(`Recording. ${left}`)

    const url = await broadcast.sample(SAMPLE_SECONDS)
    clearInterval(count)
    if (!this.sampling) return URL.revokeObjectURL(url)
    say("Playing it back. This is what the room will hear.")
    sound.src = url
    sound.addEventListener("ended", finish)
    sound.play().catch(finish)
  },

  async listDevices() {
    const devices = this.parts["device-select"]
    const microphones = await broadcast.microphones()
    devices.replaceChildren(...microphones.map((mic, i) => new Option(mic.label || `Microphone ${i + 1}`, mic.deviceId)))
    devices.disabled = microphones.length === 0
    if (broadcast.device) devices.value = broadcast.device
  },
}
