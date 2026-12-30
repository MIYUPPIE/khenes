// Live rooms arrive as HLS. On iPhones, iPads and Macs the system plays that
// itself, and must: it goes on fetching with the phone locked, where a script
// doing the same is put to sleep. Everywhere else hls.js does it. It is as big as
// the rest of the app, so it is only fetched the first time someone enters a room.
//
// Chrome also answers "maybe" to playing HLS itself and then fails on these
// segments, so what decides is whose browser it is, not what it says.
//
// A listener can arrive before the first segment is written, or be in a tunnel.
// This keeps trying for a while; when it takes longer, the player waits in another
// way and `watch` says when there is something to hear again (engine.mjs).
const WAITS_MS = [1000, 1500, 2000, 3000, 5000, 8000]
const LOOK_EVERY_MS = 3000
const LOOK_FOR_MS = 8000

export const apple = nav => /apple/i.test(nav?.vendor ?? "")

// The number of the newest segment in a playlist, and whether it is complete.
export function newest(playlist) {
  const count = playlist.match(/^#EXTINF/gm)?.length ?? 0
  const first = Number(/^#EXT-X-MEDIA-SEQUENCE:(\d+)/m.exec(playlist)?.[1] ?? 0)
  return {last: count ? first + count - 1 : -1, over: /^#EXT-X-ENDLIST/m.test(playlist)}
}

let library
function fetchHls() {
  return (library ??= new Promise((resolve, reject) => {
    const script = document.createElement("script")
    script.src = document.querySelector("meta[name='hls-src']").content
    script.onload = () => resolve(window.Hls)
    script.onerror = () => {
      library = null
      reject(new Error("could not load the live player"))
    }
    document.head.append(script)
  }))
}

export function createStream({
  loadHls = fetchHls,
  native = apple(globalThis.navigator),
  get = (...args) => fetch(...args),
  later = (fn, ms) => setTimeout(fn, ms),
  never = id => clearTimeout(id),
} = {}) {
  let current = null

  async function attach(audio, src, {onReady, onFail}) {
    detach()
    const mine = (current = {hls: null, timer: null, tries: 0, stop: null})
    const alive = () => current === mine

    const again = start => {
      if (!alive()) return
      never(mine.timer)
      if (mine.tries >= WAITS_MS.length) return onFail()
      mine.timer = later(start, WAITS_MS[mine.tries++])
    }
    const listening = {playing: () => (mine.tries = 0)}

    if (native && audio.canPlayType("application/vnd.apple.mpegurl")) {
      const start = () => {
        if (!alive()) return
        audio.src = src
        onReady()
      }
      listening.error = () => again(start)
      listen(audio, listening, mine)
      return start()
    }

    listen(audio, listening, mine)
    const Hls = await loadHls().catch(() => null)
    if (!alive()) return
    // No connection to fetch it with, most likely.
    if (!Hls) return onFail()
    if (!Hls.isSupported()) return onFail()

    const start = () => {
      if (!alive()) return
      mine.hls?.destroy()
      const hls = (mine.hls = new Hls({lowLatencyMode: false}))
      let parsed = false
      hls.on(Hls.Events.ERROR, (_event, {fatal, type}) => {
        if (!fatal || !alive()) return
        if (type === Hls.ErrorTypes.MEDIA_ERROR) return hls.recoverMediaError()
        // Once it has begun, going on with the same one also keeps its place, so
        // that a short gap in the connection costs no words.
        again(parsed && type === Hls.ErrorTypes.NETWORK_ERROR ? () => alive() && hls.startLoad() : start)
      })
      hls.on(Hls.Events.MANIFEST_PARSED, () => {
        parsed = true
        onReady()
      })
      hls.loadSource(src)
      hls.attachMedia(audio)
    }
    start()
  }

  function listen(audio, listeners, mine) {
    for (const [type, fn] of Object.entries(listeners)) audio.addEventListener(type, fn)
    mine.stop = () => {
      for (const [type, fn] of Object.entries(listeners)) audio.removeEventListener(type, fn)
    }
  }

  function detach() {
    if (!current) return
    never(current.timer)
    current.stop?.()
    current.hls?.destroy()
    current = null
  }

  // Stop and resume fetching while a room is paused.
  const rest = () => current?.hls?.stopLoad()
  const wake = () => current?.hls?.startLoad(-1)

  // The newest moment that can be played, in the audio element's own time.
  function edge(audio) {
    if (current?.hls) return current.hls.liveSyncPosition
    const {seekable} = audio
    return seekable.length ? seekable.end(seekable.length - 1) : null
  }

  // Looks at the playlist until there is something to hear. It asks the file
  // itself and not the page's connection, which may have been cut by the same
  // tunnel. `moving` waits for a segment newer than the first look showed: a room
  // whose host dropped out still has a playlist, but nothing new in it. Returns
  // a way to stop.
  function watch(src, {moving, onAir, onOver}) {
    let timer = null
    let stopped = false
    let seen = null

    const look = async () => {
      const playlist = await get(src, {cache: "no-store", signal: AbortSignal.timeout(LOOK_FOR_MS)})
        .then(response => (response.ok ? response.text() : ""))
        .catch(() => "")
      if (stopped) return
      const {last, over} = newest(playlist)
      if (last >= 0) {
        if (over) return stop(), onOver()
        if (!moving || (seen !== null && last > seen)) return stop(), onAir()
        seen ??= last
      }
      timer = later(look, LOOK_EVERY_MS)
    }
    const stop = () => {
      stopped = true
      never(timer)
    }
    look()
    return stop
  }

  return {attach, detach, rest, wake, edge, watch}
}
