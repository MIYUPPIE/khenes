// The dock: the player that stays while pages change, the host's "on air"
// strip, and the browser's line to KhenesWeb.DockLive for everything that is
// not about the current page.
import {broadcast} from "../broadcast/session.js"
import {blockAutoplay} from "../player/page.js"
import {player} from "../player/index.js"
import {connected} from "../push/index.js"
import {clock} from "../player/queue.mjs"
import {arrive} from "../ui/motion.mjs"
import {toast} from "../ui/toasts.js"
import {setUnread} from "../ui/unread.js"

const LAST_WORDS_MS = 25_000

const roomId = track => track?.kind === "room" && track.id.replace("room:", "")

export const Dock = {
  mounted() {
    const part = name => this.el.querySelector(`[data-dock="${name}"]`)
    this.bar = part("player")
    this.link = part("link")
    this.art = part("art")
    this.initial = part("initial")
    this.title = part("title")
    this.by = part("by")
    this.next = part("next")
    this.behind = part("behind")
    this.air = part("air")
    this.airTime = part("air-time")
    this.airCount = part("air-count")
    this.airTitle = part("air-title")
    this.listeners = null

    part("close").addEventListener("click", () => player.close())
    this.next.addEventListener("click", () => player.next())

    this.inView = new IntersectionObserver(entries => {
      const {isIntersecting} = entries.at(-1)
      if (isIntersecting === this.stageShown) return
      this.stageShown = isIntersecting
      this.show()
    })
    this.look = () => this.show()
    window.addEventListener("phx:page-loading-stop", this.look)
    document.addEventListener("phx:update", this.look)

    this.off = [
      player.on("change", () => this.show()),
      player.on("time", state => (this.behind.hidden = !state.behind)),
      player.on("progress", heard => this.report(heard)),
      broadcast.on(() => this.showAir()),
    ]
    blockAutoplay(() => broadcast.status !== "off")

    this.handleEvent("unread", ({count}) => setUnread(count))
    this.handleEvent("left_at", ({positions}) => player.remember(positions))
    // The inbox already shows it.
    this.handleEvent("toast", message => location.pathname !== "/notifications" && toast(message))
    this.handleEvent("listeners", ({count}) => {
      this.listeners = count
      this.show()
      this.showAir()
    })
    this.handleEvent("room_over", room => this.roomOver(room))
    this.handleEvent("outdated", () => toast({
      text: "There is a new version of Khenes.", icon: "hero-arrow-path",
      action: "Reload", onAction: () => location.reload(), stay: 60_000,
    }))
    this.reachable()

    setUnread(this.el.dataset.unread)
    this.clock = setInterval(() => this.tick(), 1000)
    player.restore()
    this.show()
    this.showAir()
  },

  // The server forgot which room this tab is in when the connection dropped.
  reconnected() {
    this.told = undefined
    this.tell()
    this.reachable()
    setUnread(this.el.dataset.unread)
  },

  // Lets push/index.js talk to the server.
  reachable() {
    connected((event, payload) => new Promise(resolve => this.pushEvent(event, payload, resolve)))
  },

  destroyed() {
    this.off.forEach(fn => fn())
    this.inView.disconnect()
    window.removeEventListener("phx:page-loading-stop", this.look)
    document.removeEventListener("phx:update", this.look)
    clearInterval(this.clock)
  },

  show() {
    const {track, status, auto, behind, hold} = player.state
    const visible = Boolean(track) && !auto && !this.onStage(track)
    const appeared = visible && this.bar.hidden
    this.bar.hidden = !visible
    document.documentElement.toggleAttribute("data-docked", visible)
    this.tell()
    if (!visible) return

    if (this.bar.dataset.trackId !== track.id || appeared) {
      this.bar.dataset.trackId = track.id
      this.bar.dataset.track = JSON.stringify(track)
      this.bar.dataset.kind = track.kind
      this.title.textContent = track.title
      this.link.href = track.href
      this.art.hidden = !track.art
      this.initial.textContent = track.by.trim().charAt(0).toUpperCase()
      this.art.onerror = () => (this.art.hidden = true)
      if (track.art) this.art.src = track.art
      this.bar.dataset.state = status
    }
    const crowd = track.kind === "room" && this.listeners ? `, ${this.listeners} listening` : ""
    this.by.textContent =
      hold === "start" ? `${track.by} starts soon`
      : hold === "line" ? "Waiting for the connection"
      : player.state.over ? "The last words"
      : track.by + crowd
    this.behind.hidden = !behind
    const following = player.upNext()
    this.next.hidden = !following
    if (following) this.next.title = `Next: ${following.title}`
    if (appeared) arrive(this.bar)
  },

  // The page may already show a large player for the same thing. The dock steps
  // in when that one is scrolled away.
  onStage(track) {
    const stage = document.querySelector(`[data-stage][data-track-id="${track.id}"]`)
    if (stage !== this.stage) {
      if (this.stage) this.inView.unobserve(this.stage)
      this.stage = stage
      this.stageShown = Boolean(stage)
      if (stage) this.inView.observe(stage)
    }
    return this.stageShown
  },

  // Someone listening hears it to the end first. The wait is for sound that
  // never arrives, on a connection that died with the room.
  roomOver({id, title}) {
    if (broadcast.room?.id === id) {
      // It closed because this browser was away. Its own line is about to hear
      // that too, and says why.
      if (broadcast.lost) return
      broadcast.stop()
    }
    const hearing = () => roomId(player.state.track) === id
    const say = () => {
      // The studio and the room show how it went without being asked.
      if (["/gatherings/new", `/gatherings/${id}`].includes(location.pathname)) return
      toast({text: `${title} has ended`, icon: "hero-signal-slash", href: `/gatherings/${id}`, action: "See how it went", stay: 10000})
    }
    if (hearing()) player.wrapUp()
    if (!hearing()) return say()
    const giveUp = setTimeout(() => hearing() && player.close(), LAST_WORDS_MS)
    const off = player.on("change", () => {
      if (hearing()) return
      off()
      clearTimeout(giveUp)
      say()
    })
  },

  // Which room this tab is hearing or hosting.
  tell() {
    const {track, status} = player.state
    const hearing = ["playing", "loading"].includes(status) && roomId(track)
    const id = broadcast.room?.id ?? (hearing || null)
    if (id === this.told) return
    this.told = id
    this.listeners = null
    this.pushEvent("room", {id})
  },

  report({track, position, heard}) {
    const spent = Math.round(heard * 1000)
    if (track.kind === "room") this.pushEvent("heard_room", {ms: spent})
    else this.pushEvent("progress", {id: track.id, at_ms: Math.round(position * 1000), ms: spent})
  },

  showAir() {
    const {status, room, error} = broadcast
    const on = status === "on"
    // The studio says this itself. Anywhere else the strip would just vanish.
    if (error && this.wasOn && location.pathname !== "/gatherings/new") {
      toast({text: error, icon: "hero-exclamation-circle", href: "/gatherings/new", action: "Studio", stay: 15000})
    }
    this.wasOn = on
    this.air.hidden = !on
    document.documentElement.toggleAttribute("data-on-air", on)
    this.tell()
    if (!on) return
    this.airTitle.textContent = room.title
    this.airCount.textContent = `${this.listeners ?? 0} listening`
    this.tick()
  },

  tick() {
    if (broadcast.since) this.airTime.textContent = clock((Date.now() - broadcast.since) / 1000)
  },
}
