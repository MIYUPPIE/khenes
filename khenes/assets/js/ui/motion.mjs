// The only file that moves anything. The rules (test/khenes_web/design_test.exs
// holds the rest of the interface to them):
//   - something moves because a person did something, or because something just
//     happened in a room. Nothing loops and nothing makes an entrance.
//   - transform and opacity only, a quarter of a second at most. A reaction
//     rising in a room may take a little longer; it carries no information.
//   - people who ask their device for less motion get none.
const still = matchMedia("(prefers-reduced-motion: reduce)")

export const calm = () => still.matches

function move(el, frames, duration = 200) {
  if (still.matches || document.hidden || !el?.animate) return null
  return el.animate(frames, {duration, easing: "cubic-bezier(.2, .8, .2, 1)"})
}

// A button that was just pressed.
export const pop = el => move(el, {transform: ["scale(1)", "scale(1.35)", "scale(1)"]}, 240)

// Something that appeared at the edge of the screen.
export const arrive = el => move(el, {transform: ["translateY(12px)", "none"], opacity: [0, 1]})

export function leave(el, then) {
  const out = move(el, {transform: ["none", "translateY(12px)"], opacity: [1, 0]}, 150)
  if (out) out.onfinish = then
  else then()
}

// A number that changed: the new one comes from above when it went up.
export function roll(el, up) {
  move(el, {transform: [`translateY(${up ? "-60%" : "60%"})`, "none"], opacity: [0, 1]})
}

// A heart or torch rising from the button that sent it.
export function rise(host, icon, x) {
  if (still.matches || document.hidden || host.childElementCount > 40) return
  const mark = document.createElement("span")
  mark.className = `rising ${icon}`
  mark.style.left = `${x}%`
  host.append(mark)
  const drift = (Math.random() - 0.5) * 40
  mark.animate(
    {transform: ["translate(0, 0) scale(.7)", `translate(${drift}px, -140px) scale(1.15)`], opacity: [1, 1, 0]},
    {duration: 1200, easing: "ease-out"},
  ).onfinish = () => mark.remove()
}
