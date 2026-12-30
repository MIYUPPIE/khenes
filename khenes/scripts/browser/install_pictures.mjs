// Takes the pictures an Android phone shows when it offers to install Khenes
// (priv/static/images/install, named in manifest.webmanifest). Run it again when
// the screens change.
//
//   DEV_DB=khenes_design RTMP_PORT=19351 node scripts/browser/install_pictures.mjs [base-url]
//
// Needs a server with the demo content from scripts/demo_seed.exs. It puts a room
// on the air for itself (scripts/demo_live.sh).
import {spawn} from "node:child_process"
import {mkdirSync} from "node:fs"
import {launch, signIn, sleep} from "./chrome.mjs"

const [base = "http://localhost:4321"] = process.argv.slice(2)
const out = "priv/static/images/install"
mkdirSync(out, {recursive: true})

const live = spawn("scripts/demo_live.sh", ["tunde@example.com", "Evening drum and verse"], {stdio: "ignore", detached: true})
const browser = await launch()
try {
  const ada = await browser.person()
  const phone = await ada.page({width: 390, height: 844, dense: 2})
  const desk = await ada.page({width: 1280, height: 800})
  await signIn(phone, base, "ada@example.com")
  await phone.goto(`${base}/gatherings`)
  const room = await phone.until(`document.querySelector("#rooms a")?.getAttribute("href")`, "the room to be on the air", 30000)

  for (const [person, text] of [["mira", "I can hear you from Accra"], ["folake", "That second drum!"]]) {
    const guest = await (await browser.person()).page({width: 390, height: 844})
    await signIn(guest, base, `${person}@example.com`)
    await guest.goto(base + room)
    await guest.type("#chat-form input", text)
    await guest.press("Enter")
  }
  await phone.goto(base + room)
  await phone.until(`document.querySelector("#stage")?.dataset.state === "playing"`, "the sound", 30000)
  await sleep(1500)
  await phone.picture(`${out}/room.png`, {full: false})
  await desk.goto(`${base}/feed`)
  await desk.picture(`${out}/desk.png`, {full: false})
  await phone.eval(`document.querySelector("[data-dock=close]").click()`)
  await phone.goto(`${base}/feed`)
  await sleep(300)
  await phone.picture(`${out}/feed.png`, {full: false})
} finally {
  await browser.close()
  process.kill(-live.pid)
}
