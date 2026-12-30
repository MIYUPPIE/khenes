// A broadcast from this device's microphone. It belongs to the tab and not to
// the studio page, so the host can read the feed or answer a comment without
// taking their room off the air. Only closing or reloading the tab ends it,
// and the browser asks first.
//
// Before that there is a check: the same microphone through the same
// processing, heard by nobody, so a host knows how they sound.
//
// The microphone runs through a small processing chain before it is recorded:
// a high-pass filter for rumble, the browser's own noise suppression, a noise
// gate (an AudioWorklet) and a compressor. Any stage a browser lacks is
// skipped: a raw microphone is better than no broadcast. MediaRecorder's
// pieces go over a Phoenix channel to Khenes.Media.BrowserBroadcastBridge.
//
// When the connection drops, the recorder keeps going and the pieces wait here
// (outbox.mjs). Once it is back the server says which one it wants next, so a
// tunnel or a dead spot costs the room a pause and not a word.
//
// Switching microphones swaps only the source node, so the recorder and the
// stream behind it never notice.
import {Socket} from "phoenix"
import {
  COMPRESSOR_SETTINGS, GATE_DEFAULTS, HIGH_PASS_FREQUENCY_HZ, HIGH_PASS_Q, MAKEUP_GAIN,
} from "../audio/voice_processing.mjs"
import {meter} from "../audio/meter.js"
import {createOutbox} from "./outbox.mjs"

const NOISE_GATE_WORKLET_URL = "/assets/js/audio/noise_gate_processor.js"

const MICROPHONE = {
  echoCancellation: true,
  noiseSuppression: true,
  autoGainControl: true,
  channelCount: 1,
  sampleRate: {ideal: 48000},
}

const mimeType = ["audio/webm;codecs=opus", "audio/webm", "audio/ogg;codecs=opus"]
  .find(type => window.MediaRecorder?.isTypeSupported(type))

const listeners = new Set()

export const broadcast = {
  supported: Boolean(mimeType && navigator.mediaDevices?.getUserMedia),
  status: "off", // off, opening, checking, starting, on
  room: null, // {id, token, title, href}
  since: null,
  muted: false,
  lost: false, // the connection is down; still recording
  device: "",
  error: null,

  on(fn) {
    listeners.add(fn)
    return () => listeners.delete(fn)
  },

  // Opens the microphone without sending anything.
  async check() {
    if (this.status !== "off") return
    update({status: "opening", error: null, muted: false})
    if (await open()) update({status: "checking"})
  },

  endCheck() {
    if (!["opening", "checking"].includes(this.status)) return
    release()
    update({status: "off"})
  },

  // A few seconds of what the room would hear, as an address to play.
  sample(seconds) {
    const sampler = new MediaRecorder(chain?.stream ?? raw, {mimeType, audioBitsPerSecond: 64_000})
    const pieces = []
    sampler.ondataavailable = ({data}) => pieces.push(data)
    sampler.start()
    setTimeout(() => sampler.state === "recording" && sampler.stop(), seconds * 1000)
    return new Promise(resolve => {
      sampler.onstop = () => resolve(URL.createObjectURL(new Blob(pieces, {type: mimeType})))
    })
  },

  async start(room) {
    if (["starting", "on"].includes(this.status)) return
    update({status: "starting", room, error: null, muted: false})
    if (!raw && !(await open())) return

    connect(room)
  },

  stop() {
    release()
    update({status: "off", room: null, since: null, lost: false})
  },

  rename(id, title) {
    if (this.room?.id !== id || this.room.title === title) return
    update({room: {...this.room, title}})
  },

  // Whether the browser would open the microphone without asking.
  async allowed() {
    try {
      return (await navigator.permissions.query({name: "microphone"})).state
    } catch {
      return "prompt" // Firefox does not say
    }
  },

  // Silence keeps flowing, so the room stays open while the host coughs.
  mute(muted = !this.muted) {
    for (const track of raw?.getAudioTracks() ?? []) track.enabled = !muted
    update({muted})
  },

  async use(deviceId) {
    if (!chain && recorder) return update({error: "This browser can only change microphones before you go live."})
    this.device = deviceId
    if (!raw) return update({})
    try {
      const next = await openMicrophone()
      const old = raw
      raw = next
      if (chain) source.disconnect()
      connectSource()
      old.getTracks().forEach(track => track.stop())
      this.mute(this.muted)
    } catch {
      update({error: "Couldn't switch to that microphone."})
    }
  },

  async microphones() {
    const devices = await navigator.mediaDevices?.enumerateDevices?.().catch(() => []) ?? []
    return devices.filter(d => d.kind === "audioinput")
  },

  asleep: () => chain?.context.state === "suspended",

  // How loud the microphone is right now, from 0 to 1.
  level: () => levels?.() ?? 0,
}

// A check that is closed while the browser is still asking must not leave the
// microphone open behind it.
async function open() {
  const wanted = (attempt = {})
  let stream
  try {
    stream = await openMicrophone()
  } catch (error) {
    if (attempt !== wanted) return false
    fail(error.name === "NotFoundError"
      ? "No microphone found. Plug one in and try again."
      : "Your browser is blocking the microphone. Allow it from the icon in the address bar, then try again.")
    return false
  }
  if (attempt !== wanted) {
    stream.getTracks().forEach(track => track.stop())
    return false
  }
  raw = stream
  try {
    chain = await buildChain()
  } catch (error) {
    console.warn("Voice processing is unavailable, sending the plain microphone.", error)
    chain = null
  }
  connectSource()
  return true
}

let attempt = null
let raw = null
let chain = null
let source = null
let levels = null
let recorder = null
let line = null // {socket, channel, outbox} of the current broadcast

function update(changes) {
  Object.assign(broadcast, changes)
  for (const fn of listeners) fn(broadcast)
}

function fail(error) {
  release()
  update({status: "off", room: null, since: null, lost: false, error})
}

function openMicrophone() {
  const {device} = broadcast
  const audio = device ? {...MICROPHONE, deviceId: {exact: device}} : MICROPHONE
  return navigator.mediaDevices.getUserMedia({audio})
}

async function buildChain() {
  // On a page nobody has touched yet the browser keeps this silent, so it is
  // not waited for: the first press wakes it (below).
  const context = new AudioContext()
  context.resume().catch(() => {})

  const highpass = new BiquadFilterNode(context, {
    type: "highpass", frequency: HIGH_PASS_FREQUENCY_HZ, Q: HIGH_PASS_Q,
  })
  const compressor = new DynamicsCompressorNode(context, COMPRESSOR_SETTINGS)
  const makeup = new GainNode(context, {gain: MAKEUP_GAIN})
  const out = context.createMediaStreamDestination()
  out.channelCount = 1
  out.channelCountMode = "explicit"

  let last = highpass
  try {
    await context.audioWorklet.addModule(NOISE_GATE_WORKLET_URL)
    const gate = new AudioWorkletNode(context, "noise-gate-processor", {
      numberOfInputs: 1, numberOfOutputs: 1, channelCount: 1, processorOptions: GATE_DEFAULTS,
    })
    last = highpass.connect(gate)
  } catch (error) {
    console.warn("The noise gate is unavailable, skipping it.", error)
  }
  last.connect(compressor).connect(makeup).connect(out)
  return {context, input: highpass, output: makeup, stream: out.stream}
}

function connectSource() {
  if (!chain) return
  source = chain.context.createMediaStreamSource(raw)
  source.connect(chain.input)
  levels ??= meter(chain.context, chain.output)
}

const REFUSED = {
  over: "The line was down too long, so the room closed. Everything heard until then is kept.",
  taken: "You're already live from another tab or device.",
}

function connect(room) {
  const socket = new Socket("/socket", {params: {token: room.token}, heartbeatIntervalMs: 5000})
  const channel = socket.channel(`broadcast:${room.id}`, {take: crypto.randomUUID()})
  const mine = (line = {socket, channel, outbox: createOutbox(piece => channel.push("chunk", piece))})
  const current = then => detail => mine === line && then(detail)

  const down = current(() => {
    mine.outbox.hold()
    if (broadcast.status === "on" && !broadcast.lost) update({lost: true})
  })
  socket.onClose(down)
  socket.onError(down)
  channel.onError(down)
  channel.on("broadcast_error", current(() => fail("The broadcast broke down, so the room closed. Try again in a moment.")))
  // Ended from another tab or device.
  channel.on("finish", current(() => broadcast.stop()))

  socket.connect()
  // Runs again every time the line comes back.
  channel.join()
    .receive("ok", current(({next}) => {
      if (!mine.outbox.resume(next)) return fail(REFUSED.over)
      if (broadcast.status === "on") return update({lost: false})
      record(mine)
      update({status: "on", since: Date.now()})
    }))
    .receive("error", current(({reason}) => fail(REFUSED[reason] ?? "Couldn't start the broadcast. Try again in a moment.")))
    .receive("timeout", current(() => {
      if (broadcast.status === "starting") fail("The server isn't answering. Check your connection and try again.")
    }))
}

function record({outbox}) {
  recorder = new MediaRecorder(chain?.stream ?? raw, {mimeType, audioBitsPerSecond: 64_000})
  recorder.ondataavailable = ({data}) => data.size > 0 && outbox.add(data.arrayBuffer())
  // One-second pieces: small enough that stopping feels immediate.
  recorder.start(1000)
}

function release() {
  attempt = null
  hangUp()
  chain?.context.close().catch(() => {})
  raw?.getTracks().forEach(track => track.stop())
  raw = chain = source = levels = recorder = line = null
}

// The last second is still in the recorder. It goes out first, then goodbye.
function hangUp() {
  if (!line) return
  const {socket, channel, outbox} = line
  const goodbye = () => outbox.empty().then(() => {
    channel.push("finish", {})
    setTimeout(() => socket.disconnect(), 1000)
  })
  if (!recorder || recorder.state === "inactive") return goodbye()
  recorder.addEventListener("stop", goodbye, {once: true})
  recorder.stop()
}

for (const press of ["pointerdown", "keydown"]) {
  document.addEventListener(press, () => broadcast.asleep() && chain.context.resume(), true)
}

window.addEventListener("beforeunload", e => {
  if (broadcast.status === "on") e.preventDefault()
})
// They chose to leave. The last second is lost, but the room is not left
// waiting a minute for someone who is not coming back.
window.addEventListener("pagehide", () => line?.channel.push("finish", {}))
