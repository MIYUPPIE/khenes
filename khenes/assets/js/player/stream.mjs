// Live rooms arrive as HLS. Safari plays that itself; everywhere else hls.js
// does, and it is as big as the rest of the app, so it is only fetched the
// first time someone enters a room.
//
// Ask for hls.js first: Chrome answers "maybe" to playing HLS itself and then
// fails on these segments.
//
// A listener can arrive before the first segment is written, and hls.js gives
// up on a 404 for good, so starting over has to happen out here.
const TRIES = 10
const WAIT_MS = 1500

let library
function loadHls() {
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

export function createStream() {
  let current = null

  async function attach(audio, src, {onReady, onFail}) {
    detach()
    const mine = (current = {hls: null, timer: null, tries: 0, stop: null})
    const alive = () => current === mine

    const again = start => {
      if (!alive()) return
      if (++mine.tries > TRIES) return onFail()
      mine.timer = setTimeout(start, WAIT_MS)
    }
    const playing = () => (mine.tries = 0)
    audio.addEventListener("playing", playing)
    mine.stop = () => audio.removeEventListener("playing", playing)

    const Hls = await loadHls().catch(() => null)
    if (!alive()) return

    if (Hls?.isSupported()) {
      const start = () => {
        if (!alive()) return
        mine.hls?.destroy()
        const hls = (mine.hls = new Hls({lowLatencyMode: false}))
        hls.on(Hls.Events.ERROR, (_event, {fatal, type}) => {
          if (!fatal) return
          if (type === Hls.ErrorTypes.MEDIA_ERROR) return hls.recoverMediaError()
          again(start)
        })
        hls.on(Hls.Events.MANIFEST_PARSED, onReady)
        hls.loadSource(src)
        hls.attachMedia(audio)
      }
      start()
    } else if (audio.canPlayType("application/vnd.apple.mpegurl")) {
      const start = () => {
        if (!alive()) return
        audio.src = src
        onReady()
      }
      const failed = () => again(start)
      audio.addEventListener("error", failed)
      const stop = mine.stop
      mine.stop = () => {
        stop()
        audio.removeEventListener("error", failed)
      }
      start()
    } else {
      onFail()
    }
  }

  function detach() {
    if (!current) return
    clearTimeout(current.timer)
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

  return {attach, detach, rest, wake, edge}
}
