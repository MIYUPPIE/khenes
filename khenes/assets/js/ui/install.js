// Khenes as an app of its own. Chrome, Edge and Samsung Internet let a page offer
// it, once; Safari does not, so there the steps are shown instead (#install-ios in
// dock_live.ex). [data-install] is a button for it, seen only where it does something.
const root = document.documentElement
const nav = navigator

export const installed = () => matchMedia("(display-mode: standalone)").matches || nav.standalone === true
// An iPad says it is a Mac, with a touch screen no Mac has.
export const iphone = () => /iPhone|iPad|iPod/.test(nav.userAgent) || (nav.platform === "MacIntel" && nav.maxTouchPoints > 1)

// What an iPhone shows while the app opens. It wants a picture of exactly its own
// screen, of which there are dozens, so this draws the one it needs. Without it
// people look at a white screen. The phone reads it when Khenes is added.
async function openingPicture() {
  const mark = new Image()
  mark.src = "/images/logo.svg"
  await mark.decode()
  const [wide, high, dense] = [screen.width, screen.height, devicePixelRatio]
  for (const [scheme, paper] of [["light", "#fbfaf8"], ["dark", "#121110"]]) {
    const canvas = Object.assign(document.createElement("canvas"), {width: wide * dense, height: high * dense})
    const pen = canvas.getContext("2d")
    pen.fillStyle = paper
    pen.fillRect(0, 0, canvas.width, canvas.height)
    const width = canvas.width * 0.5
    const height = (width * mark.naturalHeight) / mark.naturalWidth
    pen.drawImage(mark, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height)
    document.head.append(Object.assign(document.createElement("link"), {
      rel: "apple-touch-startup-image",
      media: `(prefers-color-scheme: ${scheme}) and (orientation: portrait)`,
      href: canvas.toDataURL("image/png"),
    }))
  }
}
if (iphone() && !installed()) openingPicture().catch(() => {})

let offer = null
const show = () => root.toggleAttribute("data-installable", !installed() && (Boolean(offer) || iphone()))

window.addEventListener("beforeinstallprompt", e => {
  e.preventDefault()
  offer = e
  show()
})
window.addEventListener("appinstalled", () => {
  offer = null
  show()
})
document.addEventListener("click", async e => {
  if (!e.target.closest("[data-install]")) return
  if (!offer) return document.getElementById("install-ios")?.showModal()
  const asked = offer
  offer = null
  await asked.prompt()
  show()
})
show()
