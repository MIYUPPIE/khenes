// Small per-browser choices. Storage can be full or forbidden (private
// windows), so a choice that cannot be kept still works until the tab closes.
const KEY = "khenes:prefs"
const defaults = {autoplay: true, rate: 1}

function read() {
  try {
    return {...defaults, ...JSON.parse(localStorage.getItem(KEY))}
  } catch {
    return {...defaults}
  }
}

const kept = read()

export const prefs = {
  get: key => kept[key],
  set(key, value) {
    kept[key] = value
    try {
      localStorage.setItem(KEY, JSON.stringify(kept))
    } catch {}
  },
}
