// Photo sets. The browser does the swiping (CSS scroll snap); this keeps the
// counter and dots in step, and moves on by itself, once round, until someone
// touches it.
import {calm} from "./motion.mjs"

const EVERY_MS = 3500

function sync(set) {
  const strip = set.querySelector("[data-slides]")
  const at = Math.round(strip.scrollLeft / Math.max(1, strip.clientWidth))
  set.querySelector("[data-counter]").textContent = `${at + 1}/${strip.childElementCount}`
  set.querySelectorAll("[data-dot]").forEach((dot, i) => dot.toggleAttribute("data-on", i === at))
  return at
}

function show(set, index) {
  const strip = set.querySelector("[data-slides]")
  const count = strip.childElementCount
  strip.scrollTo({left: ((index + count) % count) * strip.clientWidth, behavior: calm() ? "auto" : "smooth"})
}

const stopped = new WeakSet()
const timers = new WeakMap()
function rest(set) {
  clearInterval(timers.get(set))
  timers.delete(set)
}

const inView = new IntersectionObserver(entries => {
  for (const {target: set, intersectionRatio} of entries) {
    if (intersectionRatio < 0.6) rest(set)
    else if (!timers.has(set) && !stopped.has(set) && !calm()) {
      timers.set(set, setInterval(() => {
        const at = sync(set)
        show(set, at + 1)
        if (at + 2 >= set.querySelector("[data-slides]").childElementCount) {
          stopped.add(set)
          rest(set)
        }
      }, EVERY_MS))
    }
  }
}, {threshold: [0, 0.6]})

const seen = new WeakSet()
function watch() {
  for (const set of document.querySelectorAll("[data-carousel]")) {
    if (seen.has(set)) continue
    seen.add(set)
    inView.observe(set)
    set.querySelector("[data-slides]").addEventListener("scroll", () => sync(set), {passive: true})
    const touched = () => (stopped.add(set), rest(set))
    set.addEventListener("pointerdown", touched)
    set.addEventListener("wheel", touched, {passive: true})
    set.addEventListener("click", e => {
      const by = e.target.closest("[data-turn]")?.dataset.turn
      if (by) show(set, sync(set) + Number(by))
    })
  }
}
document.addEventListener("phx:update", watch)
window.addEventListener("phx:page-loading-stop", watch)
