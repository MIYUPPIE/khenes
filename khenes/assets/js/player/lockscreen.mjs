// What is playing, on the lock screen, in the car and under the keys of a
// headset. The buttons there are the ones that make sense: a live room has play
// and pause, a recording can also be moved through.
//
// It also tells the phone what kind of sound this is. "playback" is what a radio
// or a podcast is: it goes on when the screen is locked, and the switch on the
// side of an iPhone that silences games does not silence it. While the
// microphone is open that has to change, or the phone would close it.
export function lockscreen({player, session, audioSession, Metadata, speaking = () => false}) {
  const {state} = player

  const handlers = {}
  const on = (action, handle) => {
    handlers[action] = handle
    try {
      session?.setActionHandler(action, handle)
    } catch {} // an action this browser does not know
  }

  function kind() {
    if (!audioSession) return
    const wanted = speaking() ? "play-and-record" : state.track ? "playback" : "auto"
    if (audioSession.type !== wanted) audioSession.type = wanted
  }

  function show() {
    if (!session) return
    const {track, hold} = state
    session.metadata = track && Metadata
      ? new Metadata({
          title: track.title,
          artist: track.by,
          album: hold === "start" ? "Starts soon on Khenes" : track.kind === "room" ? "Live on Khenes" : "Khenes",
          artwork: track.art
            ? [{src: track.art}]
            : [192, 512].map(n => ({src: `/images/icons/icon-${n}.png`, sizes: `${n}x${n}`, type: "image/png"})),
        })
      : null
  }

  function buttons() {
    const recording = state.track?.kind === "post"
    on("play", () => player.play())
    on("pause", () => player.pause())
    on("stop", () => player.close())
    on("seekbackward", recording ? () => player.skip(-15) : null)
    on("seekforward", recording ? () => player.skip(15) : null)
    on("seekto", recording ? ({seekTime}) => player.seek(seekTime) : null)
    on("previoustrack", recording ? () => player.previous() : null)
    on("nexttrack", player.upNext() ? () => player.next() : null)
  }

  // Loading counts as playing: a phone that is told it stopped takes the buttons
  // away, and the page's right to go on with them.
  function status() {
    if (!session) return
    session.playbackState = !state.track ? "none" : ["playing", "loading"].includes(state.status) ? "playing" : "paused"
    if (!session.setPositionState) return
    try {
      if (state.track?.kind === "post" && state.duration > 0) {
        session.setPositionState({
          duration: state.duration,
          position: Math.min(state.position, state.duration),
          playbackRate: state.rate,
        })
      } else {
        session.setPositionState()
      }
    } catch {} // the length is not known yet
  }

  let shown = null
  player.on("track", () => {
    kind()
    buttons()
  })
  player.on("change", () => {
    const now = `${state.track?.id}:${state.hold}`
    if (now !== shown) show()
    shown = now
    status()
  })

  // A phone call takes the sound away. When it is over the phone says so, and
  // the room goes on. Pulling out the headphones is not an interruption, and
  // must not start it again out loud.
  let interrupted = false
  audioSession?.addEventListener?.("statechange", () => {
    if (audioSession.state === "interrupted") interrupted = true
    else if (interrupted && audioSession.state === "active") {
      interrupted = false
      player.resume()
    }
  })
  buttons()
  return {kind, press: action => handlers[action]?.()}
}
