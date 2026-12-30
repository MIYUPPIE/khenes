// Dialogs are the browser's own <dialog>: it keeps the focus inside, closes on
// Escape and puts the focus back afterwards. This opens and closes them from
// buttons and from the server, and lets a press outside close them.
//
//   data-dialog-open="id"   on a button: opens that dialog
//   data-dialog-close       on anything inside one: closes it
//   data-on-close           on the dialog: LiveView JS to run once it is closed
//   "dialog" event          {id, open} from the server
import {arrive} from "./motion.mjs"

function open(dialog) {
  if (!dialog || dialog.open) return
  dialog.showModal()
  arrive(dialog)
}

const outside = (dialog, {clientX: x, clientY: y}) => {
  const box = dialog.getBoundingClientRect()
  return x < box.left || x > box.right || y < box.top || y > box.bottom
}

// A press that starts inside and ends outside is someone selecting text.
let began = null
document.addEventListener("pointerdown", e => {
  began = e.target.matches?.("dialog[open]") && outside(e.target, e) ? e.target : null
})

document.addEventListener("click", e => {
  const opener = e.target.closest("[data-dialog-open]")
  if (opener) open(document.getElementById(opener.dataset.dialogOpen))
  else if (e.target.closest("[data-dialog-close]")) e.target.closest("dialog").close()
  else if (began === e.target && outside(began, e)) began.close()
})

window.addEventListener("phx:dialog", ({detail}) => {
  const dialog = document.getElementById(detail.id)
  detail.open ? open(dialog) : dialog?.close()
})

// The page behind a dialog stays where it is. (Taking its scrollbar away would
// do that too, and would make everything jump sideways.)
const hold = e => {
  const dialog = document.querySelector("dialog[open]")
  if (dialog && !(e.target.closest?.("dialog") === dialog && scrolls(e.target, dialog))) e.preventDefault()
}
const scrolls = (el, dialog) => {
  for (let at = el; at && at !== dialog.parentElement; at = at.parentElement) {
    if (at.scrollHeight > at.clientHeight + 1 && getComputedStyle(at).overflowY !== "visible") return true
  }
  return false
}
document.addEventListener("wheel", hold, {passive: false})
document.addEventListener("touchmove", hold, {passive: false})

// "close" does not bubble.
document.addEventListener("close", e => {
  const js = e.target.dataset?.onClose
  if (js) window.liveSocket.execJS(e.target, js)
}, true)
