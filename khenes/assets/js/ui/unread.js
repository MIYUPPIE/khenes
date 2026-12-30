// The unread count, kept in one place and shown by CSS wherever a badge is
// (.unread in app.css), in the tab title and on the installed app's icon.
// Pages come and go without having to know the number.
let count = 0
const title = document.querySelector("title")

function retitle() {
  const plain = document.title.replace(/^\(\d+\+?\) /, "")
  const wanted = count > 0 ? `(${label()}) ${plain}` : plain
  if (document.title !== wanted) document.title = wanted
}
const label = () => (count > 99 ? "99+" : String(count))

export function setUnread(n) {
  count = Number(n) || 0
  const root = document.documentElement
  root.toggleAttribute("data-unread", count > 0)
  root.style.setProperty("--unread", `"${label()}"`)
  retitle()
  const done = count ? navigator.setAppBadge?.(count) : navigator.clearAppBadge?.()
  done?.catch(() => {})
}

// LiveView rewrites the title on every page.
new MutationObserver(retitle).observe(title, {childList: true, characterData: true, subtree: true})
