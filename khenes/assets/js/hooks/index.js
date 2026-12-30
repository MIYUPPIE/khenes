import {broadcast} from "../broadcast/session.js"
import {audio, player} from "../player/index.js"
import {clock} from "../player/queue.mjs"
import {calm, rise} from "../ui/motion.mjs"
import {BrowserBroadcast} from "./broadcast_panel.js"
import {Dock} from "./dock.js"
import {VoiceRecorder} from "./voice_recorder.js"

// Counts up from data-since (unix milliseconds), without asking the server.
const Elapsed = {
  mounted() {
    const tick = () => (this.el.textContent = clock((Date.now() - Number(this.el.dataset.since)) / 1000))
    tick()
    this.timer = setInterval(tick, 1000)
  },
  destroyed() {
    clearInterval(this.timer)
  },
}

// A value to take somewhere else: [data-copy] copies the <code> inside, and
// [data-reveal] shows it when it is written in dots.
const Copy = {
  mounted() {
    const code = this.el.querySelector("code")
    const reveal = this.el.querySelector("[data-reveal]")
    reveal?.addEventListener("click", () => {
      const shown = reveal.getAttribute("aria-pressed") !== "true"
      reveal.setAttribute("aria-pressed", String(shown))
      code.toggleAttribute("data-shown", shown)
    })
    const copy = this.el.querySelector("[data-copy]")
    copy.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(code.textContent.trim())
      } catch {
        // Not allowed here: select it, so that Ctrl+C does.
        return getSelection().selectAllChildren(code)
      }
      copy.dataset.copied = "true"
      clearTimeout(this.timer)
      this.timer = setTimeout(() => delete copy.dataset.copied, 1500)
    })
  },
}

// Keeps what someone is writing if they leave the page or lose signal, until the
// server says it is published. The form is gone by then, so this waits outside.
const draftKey = name => `khenes:draft:${name}`
window.addEventListener("phx:published", ({detail}) => localStorage.removeItem(draftKey(detail.draft)))

const Draft = {
  mounted() {
    this.key = draftKey(this.el.dataset.draft)
    this.counter = document.getElementById(this.el.dataset.counter)
    const saved = this.read()
    if (saved && !this.el.value) {
      this.el.value = saved
      this.el.dispatchEvent(new Event("input", {bubbles: true}))
    }
    this.el.addEventListener("input", () => (this.write(this.el.value), this.count()))
    this.count()
    this.el.focus()
  },
  updated() {
    if (!this.el.value) this.el.value = this.read() ?? ""
    this.count()
  },
  read() {
    try {
      return localStorage.getItem(this.key)
    } catch {
      return null
    }
  },
  write(text) {
    try {
      text ? localStorage.setItem(this.key, text) : localStorage.removeItem(this.key)
    } catch {}
  },
  // Only once it matters.
  count() {
    const left = this.el.maxLength - this.el.value.length
    this.counter.textContent = left < 500 ? `${left} left` : ""
    this.el.style.height = "auto"
    this.el.style.height = `${this.el.scrollHeight + 2}px`
  },
}

// A list of posts that goes on as it is read. It asks for more a screen before
// the end, and remembers how long it had become, so that Back returns to the
// same post and not to a shorter page (app.js sends the number).
const key = path => `khenes:posts:${path}`
export const lengthOf = path => Number(sessionStorage.getItem(key(path))) || 0

const Feed = {
  mounted() {
    this.path = location.pathname
    this.near = new IntersectionObserver(entries => {
      if (entries.at(-1).isIntersecting) this.pushEvent("more", {})
    }, {rootMargin: "0px 0px 900px"})
    this.updated()
  },
  // Watching again reports at once, so a short page fills a tall screen.
  updated() {
    sessionStorage.setItem(key(this.path), this.el.childElementCount)
    this.near.disconnect()
    const more = document.getElementById(this.el.dataset.more)
    if (more) this.near.observe(more)
  },
  destroyed() {
    this.near.disconnect()
  },
}

let sound = null // what the player is playing, to look at

// What surrounds a live room: taps gathered up and sent a few times a second,
// everyone's hearts rising over the player, and bars that follow the sound.
const RoomStage = {
  mounted() {
    this.taps = {heart: 0, torch: 0}
    this.mine = {heart: 0, torch: 0}

    this.el.addEventListener("click", e => {
      const kind = e.target.closest("[data-tap]")?.dataset.tap
      if (!kind) return
      this.taps[kind] += 1
      this.mine[kind] += 1
      this.float(kind)
      navigator.vibrate?.(8)
      this.timer ??= setTimeout(() => this.send(), 300)
    })

    // The room's count includes this person's own taps, already shown.
    this.handleEvent("reacted", fresh => {
      for (const kind of ["heart", "torch"]) {
        const own = Math.min(this.mine[kind], fresh[kind])
        this.mine[kind] -= own
        const others = Math.min(12, fresh[kind] - own)
        for (let i = 0; i < others; i++) setTimeout(() => this.float(kind), Math.random() * 250)
      }
    })

    this.arrive()
    this.listen()
  },

  // The page is the same when a waiting room goes live or a live one ends, so
  // it is told.
  updated() {
    this.arrive()
    this.wrapUp()
  },

  destroyed() {
    clearTimeout(this.timer)
    this.stopWaiting?.()
    cancelAnimationFrame(this.frame)
    this.ears?.close()
  },

  // Walking into a room means wanting to hear it. A browser that has seen no
  // tap yet refuses, and the button waits.
  arrive() {
    const host = this.el.querySelector("[data-enter]")
    if (!host || this.entered === host.dataset.trackId) return
    this.entered = host.dataset.trackId
    if (broadcast.status === "off" && player.state.track?.id !== this.entered) {
      player.play(JSON.parse(host.dataset.track))
    }
  },

  // It has ended, and the page keeps the player for whoever is still hearing the
  // last words. Someone who isn't goes straight on to how it went.
  wrapUp() {
    if (this.stopWaiting || !this.el.querySelector("[data-last-words]")) return
    const done = () => {
      const {track, status} = player.state
      if (track?.id === this.entered && ["playing", "loading"].includes(status)) return
      this.stopWaiting()
      this.pushEvent("heard_out", {})
    }
    this.stopWaiting = player.on("change", done)
    done()
  },

  send() {
    this.timer = null
    this.pushEvent("react", this.taps)
    this.taps = {heart: 0, torch: 0}
  },

  float(kind) {
    const icon = kind === "heart" ? "hero-heart-solid" : "hero-fire-solid"
    // Looked up each time: a waiting room has none until it goes live.
    const air = this.el.querySelector("[data-air]")
    if (air) rise(air, icon, 8 + Math.random() * 84)
  },

  // Bars over the real signal, where the browser can listen in without
  // getting between the sound and the speakers. Elsewhere they stay flat.
  listen() {
    const bars = [...this.el.querySelectorAll("[data-bar]")]
    if (!bars.length || !audio.captureStream || calm()) return
    let analyser, bins, heard
    const draw = () => {
      this.frame = requestAnimationFrame(draw)
      const playing = player.state.status === "playing" && player.state.track?.id === this.entered
      if (!playing) return bars.forEach(bar => bar.style.removeProperty("transform"))
      // Asked for once: every call makes another copy, silent at first.
      sound ??= audio.captureStream()
      const [track] = sound.getAudioTracks()
      if (!track) return
      if (heard !== track.id) {
        heard = track.id
        this.ears ??= new AudioContext()
        analyser = new AnalyserNode(this.ears, {fftSize: 256, smoothingTimeConstant: 0.75})
        bins = new Uint8Array(analyser.frequencyBinCount)
        this.ears.createMediaStreamSource(new MediaStream([track])).connect(analyser)
      }
      analyser.getByteFrequencyData(bins)
      bars.forEach((bar, i) => {
        // voices live in the lower third
        const from = Math.floor((i / bars.length) ** 1.4 * 44)
        const to = Math.max(from + 1, Math.floor(((i + 1) / bars.length) ** 1.4 * 44))
        const level = Math.max(...bins.subarray(from, to)) / 255
        bar.style.transform = `scaleY(${Math.max(0.06, level).toFixed(3)})`
      })
    }
    draw()
  },
}

export const hooks = {BrowserBroadcast, Copy, Dock, Draft, Elapsed, Feed, RoomStage, VoiceRecorder}
