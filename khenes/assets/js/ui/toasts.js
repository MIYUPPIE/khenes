// Short messages at the edge of the screen. They answer something the person
// did ("Link copied") or tell them about someone else ("Ada hearted your
// post"), with at most one thing to do about it.
import {arrive, leave} from "./motion.mjs"

const MOST = 3

const make = (tag, className, text) => {
  const el = document.createElement(tag)
  el.className = className
  if (text) el.textContent = text
  return el
}

const go = (href, className, text) => {
  const link = make("a", className, text)
  link.href = href
  link.dataset.phxLink = "redirect"
  link.dataset.phxLinkState = "push"
  return link
}

export function toast({who, text, face, icon, href, action, onAction, stay = 5000}) {
  const list = document.getElementById("toasts")
  // Already looking at it.
  if (!list || (href && href === location.pathname)) return
  while (list.childElementCount >= MOST) list.firstElementChild.remove()

  const el = make("div", "toast")
  if (face) {
    const img = make("img", "size-9 rounded-full object-cover shrink-0")
    img.src = face
    img.alt = ""
    img.onerror = () => img.remove()
    el.append(img)
  } else {
    el.append(make("span", `${icon ?? "hero-check"} size-5 shrink-0 text-red`))
  }

  const words = href ? go(href, "flex-1 min-w-0") : make("p", "flex-1 min-w-0")
  if (who) words.append(make("strong", "font-semibold", who), " ")
  words.append(text)
  el.append(words)

  const dismiss = () => {
    clearTimeout(timer)
    leave(el, () => el.remove())
  }
  if (action) {
    const button = href ? go(href, "btn btn-primary btn-sm", action) : make("button", "btn btn-sm", action)
    button.addEventListener("click", () => {
      onAction?.()
      dismiss()
    })
    el.append(button)
  }
  words.addEventListener("click", dismiss)
  const close = make("button", "text-ink-3 hover:text-ink cursor-pointer shrink-0")
  close.type = "button"
  close.setAttribute("aria-label", "Dismiss")
  close.append(make("span", "hero-x-mark size-4 block"))
  close.addEventListener("click", dismiss)
  el.append(close)

  // It waits while someone is reading it or about to press it.
  let timer
  const wait = () => (timer = setTimeout(dismiss, stay))
  el.addEventListener("pointerenter", () => clearTimeout(timer))
  el.addEventListener("pointerleave", wait)
  el.addEventListener("focusin", () => clearTimeout(timer))
  wait()

  list.append(el)
  arrive(el)
  return dismiss
}
