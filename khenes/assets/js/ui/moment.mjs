// Times on the reader's own clock. The server writes UTC (PlanComponents.moment/1)
// because it does not know where they are; this says it again, properly.
const DAY = 86_400_000

const midnight = date => new Date(date.getFullYear(), date.getMonth(), date.getDate())
export const daysUntil = (at, now) => Math.round((midnight(at) - midnight(now)) / DAY)

const time = (at, locale) => at.toLocaleTimeString(locale, {hour: "numeric", minute: "2-digit"})
const two = n => String(n).padStart(2, "0")
const count = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`

function full(at, now, locale) {
  const days = daysUntil(at, now)
  const day =
    days === 0 ? "Today"
    : days === 1 ? "Tomorrow"
    : days === -1 ? "Yesterday"
    : days > 1 && days < 7 ? at.toLocaleDateString(locale, {weekday: "long"})
    : at.toLocaleDateString(locale, {
        weekday: "short", day: "numeric", month: "short",
        ...(at.getFullYear() === now.getFullYear() || Math.abs(days) < 60 ? {} : {year: "numeric"}),
      })
  return `${day}, ${time(at, locale)}`
}

function until(at, now) {
  const seconds = Math.ceil((at - now) / 1000)
  if (seconds <= -600) return "running late"
  if (seconds <= 0) return "any moment now"
  if (seconds < 3600) return `in ${Math.floor(seconds / 60)}:${two(seconds % 60)}`
  const minutes = Math.floor(seconds / 60)
  const hours = Math.floor(minutes / 60)
  if (hours < 6) return `in ${hours} h ${minutes % 60 ? `${minutes % 60} min` : ""}`.trim()
  // "Tomorrow, in 1 day" says nothing.
  if (hours < 36) return `in ${hours} h`
  return `in ${count(daysUntil(at, now), "day")}`
}

export function say(as, at, now = new Date(), locale = undefined) {
  if (as === "until") return until(at, now)
  if (as === "day") return String(at.getDate())
  if (as === "month") return at.toLocaleDateString(locale, {month: "short"})
  return full(at, now, locale)
}

// What a datetime-local field takes: this moment on this clock.
export const local = (at = new Date()) =>
  `${at.getFullYear()}-${two(at.getMonth() + 1)}-${two(at.getDate())}T${two(at.getHours())}:${two(at.getMinutes())}`
