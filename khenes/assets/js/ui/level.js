// A sound level, drawn as a row of bars that fill from the left. It moves only
// because there is sound, and stops when the element is gone or hidden.
import {calm} from "./motion.mjs"

const BARS = 24

export function paintLevel(host, level) {
  host.replaceChildren(...Array.from({length: BARS}, () => document.createElement("span")))
  const bars = [...host.children]
  let shown = 0
  let frame
  const draw = () => {
    frame = requestAnimationFrame(draw)
    if (!host.offsetParent) return
    const now = level()
    // Up at once, down slowly, the way a meter on a desk does.
    shown = calm() ? now : Math.max(now, shown - 0.02)
    const lit = Math.round(shown * BARS)
    bars.forEach((bar, i) => bar.toggleAttribute("data-on", i < lit))
  }
  draw()
  return () => cancelAnimationFrame(frame)
}
