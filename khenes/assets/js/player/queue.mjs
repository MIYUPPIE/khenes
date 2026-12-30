// What plays next, and the sums around playing. No browser in here, so every
// rule is tested directly (queue.test.mjs).

export function after(queue, id) {
  const at = queue.findIndex(track => track.id === id)
  return at === -1 ? null : (queue[at + 1] ?? null)
}

export function before(queue, id) {
  const at = queue.findIndex(track => track.id === id)
  return at < 1 ? null : queue[at - 1]
}

export function clock(seconds) {
  const all = Math.max(0, Math.floor(Number.isFinite(seconds) ? seconds : 0))
  const two = n => String(n).padStart(2, "0")
  const [h, m, s] = [Math.floor(all / 3600), Math.floor((all % 3600) / 60), all % 60]
  return h > 0 ? `${h}:${two(m)}:${two(s)}` : `${m}:${two(s)}`
}

const RATES = [1, 1.25, 1.5, 1.75, 2, 0.75]
export const nextRate = rate => RATES[(RATES.indexOf(rate) + 1) % RATES.length]

// Seconds actually heard between two looks at the playhead. A jump is a seek,
// not listening, and time at double speed is worth half on the wall clock.
export function listened(from, to, rate = 1) {
  const moved = to - from
  return moved > 0 && moved < 3 * rate ? moved / rate : 0
}

// Close enough to the end that carrying on from here would be pointless.
export const nearEnd = (position, duration) => duration > 0 && position > duration - 3

// What was playing when the tab closed, if it is still worth offering.
const HALF_A_DAY = 12 * 60 * 60 * 1000
export function restorable(saved, now) {
  const {track, position, at} = saved ?? {}
  if (!track?.id || !track.src || track.kind !== "post") return null
  if (!(now - at < HALF_A_DAY) || nearEnd(position, track.duration)) return null
  return {track, position: Math.max(0, position || 0)}
}
