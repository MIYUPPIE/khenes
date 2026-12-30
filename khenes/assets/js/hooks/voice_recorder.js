// Records a voice tiding: press, speak, listen back, keep it or start again.
// The finished recording is handed to LiveView as an ordinary upload; the
// server turns it into something every phone can play.
import {meter} from "../audio/meter.js"
import {player} from "../player/index.js"
import {clock} from "../player/queue.mjs"

const mimeType = ["audio/webm;codecs=opus", "audio/mp4", "audio/webm"]
  .find(type => window.MediaRecorder?.isTypeSupported(type))
const EVERY_MS = 80 // one bar of the drawing

export const VoiceRecorder = {
  mounted() {
    const part = name => this.el.querySelector(`[data-rec="${name}"]`)
    this.parts = {idle: part("idle"), live: part("live"), review: part("review")}
    this.note = part("note")
    this.canvas = part("wave")
    this.time = part("time")
    this.most = Number(this.el.dataset.max)
    this.sound = new Audio()
    this.replay = part("replay")
    this.levels = []

    part("start").addEventListener("click", () => this.start())
    part("stop").addEventListener("click", () => this.finish())
    part("discard").addEventListener("click", () => this.discard())
    this.replay.addEventListener("click", () => (this.sound.paused ? (player.pause(), this.sound.play()) : this.sound.pause()))
    for (const event of ["play", "pause", "ended"]) {
      this.sound.addEventListener(event, () => (this.replay.dataset.state = this.sound.paused ? "idle" : "playing"))
    }
    this.sound.addEventListener("timeupdate", () => {
      this.draw(this.sound.currentTime / this.length)
      this.time.textContent = `${clock(this.sound.currentTime)} / ${clock(this.length)}`
    })
    if (!mimeType || !navigator.mediaDevices?.getUserMedia) {
      part("start").disabled = true
      this.say("This browser can't record sound.")
    }
    this.go("idle")
  },

  // The server forgot everything when the connection dropped. A recording that
  // is going on, or waiting to be published, is still here.
  reconnected() {
    const step = Object.keys(this.parts).find(name => !this.parts[name].hidden)
    this.pushEventTo(this.el, "recorder", {step})
    if (step === "review") this.hand()
  },

  destroyed() {
    this.release()
    this.sound.pause()
    if (this.url) URL.revokeObjectURL(this.url)
  },

  go(step) {
    for (const [name, el] of Object.entries(this.parts)) el.hidden = name !== step
    this.canvas.hidden = this.time.hidden = step === "idle"
    this.pushEventTo(this.el, "recorder", {step})
  },

  say(text) {
    this.note.textContent = text
    this.note.hidden = !text
  },

  async start() {
    this.say("")
    player.pause()
    try {
      this.stream = await navigator.mediaDevices.getUserMedia({audio: {echoCancellation: true, noiseSuppression: true, autoGainControl: true}})
    } catch {
      return this.say("Khenes needs your microphone to record. Allow it in your browser and try again.")
    }
    this.context = new AudioContext()
    const level = meter(this.context, this.context.createMediaStreamSource(this.stream))
    this.levels = []
    this.pieces = []
    this.recorder = new MediaRecorder(this.stream, {mimeType, audioBitsPerSecond: 96_000})
    this.recorder.ondataavailable = ({data}) => data.size && this.pieces.push(data)
    this.recorder.onstop = () => this.review()
    this.recorder.start(1000)
    this.began = performance.now()
    this.go("live")
    this.timer = setInterval(() => {
      this.length = (performance.now() - this.began) / 1000
      this.levels.push(level())
      this.draw(1)
      this.time.textContent = `${clock(this.length)} / ${clock(this.most)}`
      if (this.length >= this.most) this.finish()
    }, EVERY_MS)
  },

  finish() {
    if (this.recorder?.state === "recording") this.recorder.stop()
    this.release()
  },

  release() {
    clearInterval(this.timer)
    this.stream?.getTracks().forEach(track => track.stop())
    this.context?.close().catch(() => {})
    this.stream = this.context = null
  },

  review() {
    if (!this.el.isConnected) return
    if (this.length < 1) return this.discard("That was too short. Hold on for at least a second.")
    const blob = new Blob(this.pieces, {type: mimeType.split(";")[0]})
    const extension = mimeType.includes("mp4") ? "m4a" : "webm"
    this.file = {blob, name: `voice.${extension}`}
    this.url = URL.createObjectURL(blob)
    this.sound.src = this.url
    this.go("review")
    this.time.textContent = clock(this.length)
    this.draw(0)
    this.hand()
  },

  hand() {
    // A new File each time: LiveView marks the ones it has begun to send, and
    // would not send the same one again.
    const {blob, name} = this.file
    this.uploadTo(this.el.dataset.target, "voice", [new File([blob], name, {type: blob.type})])
  },

  discard(why = "") {
    this.sound.pause()
    if (this.url) URL.revokeObjectURL(this.url)
    this.url = null
    this.say(typeof why === "string" ? why : "")
    this.go("idle")
  },

  // While recording, the last few seconds; afterwards, all of it.
  draw(played) {
    const {canvas} = this
    const scale = devicePixelRatio
    const [width, height] = [canvas.clientWidth, canvas.clientHeight]
    if (!width) return
    canvas.width = width * scale
    canvas.height = height * scale
    const ctx = canvas.getContext("2d")
    ctx.scale(scale, scale)
    const style = getComputedStyle(canvas)
    const [red, quiet] = [style.getPropertyValue("--red"), style.getPropertyValue("--rule-strong")]
    const room = Math.floor(width / 4)
    const recording = !this.parts.live.hidden
    const bars = recording ? this.levels.slice(-room) : squeeze(this.levels, room)
    bars.forEach((level, i) => {
      const tall = Math.max(2, level * height)
      ctx.fillStyle = recording || i / bars.length < played ? red : quiet
      ctx.fillRect(i * 4, (height - tall) / 2, 2.5, tall)
    })
  },
}

function squeeze(levels, room) {
  if (levels.length <= room) return levels
  return Array.from({length: room}, (_, i) =>
    Math.max(...levels.slice(Math.floor((i * levels.length) / room), Math.ceil(((i + 1) * levels.length) / room))))
}
