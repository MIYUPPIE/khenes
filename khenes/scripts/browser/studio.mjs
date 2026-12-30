// Runs a whole broadcast in a real browser, microphone included, and fails when
// anything the host or a listener was promised does not happen:
//
//   set up, check the sound, go live, a guest hears it on a phone,
//   the host's connection dies and comes back, the host ends it,
//   the guest hears the last words, and the recording has all of it.
//   Then the same ending once more with an encoder, as OBS would be.
//
//   node scripts/browser/studio.mjs [base-url] [picture-dir]
//
// Needs a server with the demo content from scripts/demo_seed.exs, and ffmpeg.
import {spawn} from "node:child_process"
import {mkdirSync} from "node:fs"
import {connect, createServer} from "node:net"
import {join} from "node:path"
import {launch, signIn, sleep} from "./chrome.mjs"

const [base = "http://localhost:4321", out = "tmp/studio"] = process.argv.slice(2)
mkdirSync(out, {recursive: true})

// The host reaches the server through here, so their line can be cut for real:
// every open connection dies and no new one gets through.
async function cable(target) {
  const {hostname, port} = new URL(target)
  const open = new Set()
  let cut = false
  const server = createServer(near => {
    if (cut) return near.destroy()
    const far = connect(port, hostname)
    for (const [from, to] of [[near, far], [far, near]]) {
      open.add(from)
      from.pipe(to)
      from.on("error", () => to.destroy())
      from.on("close", () => (open.delete(from), to.destroy()))
    }
  })
  await new Promise(r => server.listen(0, "localhost", r))
  return {
    url: `http://localhost:${server.address().port}`,
    cut() {
      cut = true
      for (const socket of open) socket.destroy()
    },
    mend: () => (cut = false),
    close: () => (server.close(), open.forEach(s => s.destroy())),
  }
}

const started = Date.now()
const say = text => console.log(`${((Date.now() - started) / 1000).toFixed(1).padStart(5)}s  ${text}`)
const seconds = text => text.split(":").reduce((sum, part) => sum * 60 + Number(part), 0)
const check = (truth, text) => {
  if (!truth) throw new Error(text)
  say(text)
}

const line = await cable(base)
const browser = await launch()
const pages = []
try {
  const host = await (await browser.person()).page({width: 1280, height: 860})
  host.label = "host"
  const guest = await (await browser.person()).page({width: 390, height: 844})
  guest.label = "guest"
  pages.push(host, guest)
  const shot = (page, name) => page.picture(join(out, `${name}.png`), {full: false})

  await signIn(host, line.url, "folake@example.com")
  await host.goto(`${line.url}/gatherings/new`)
  // A room left open by an earlier run.
  if (await host.eval(`!!document.querySelector("#studio")`)) {
    await host.click((await host.eval(`!!document.querySelector("#discard")`)) ? "#discard" : "#end-gathering")
    if (await host.eval(`!!document.querySelector("#end-room[open]")`)) {
      await host.click("#end-room .btn-primary, #end-room [phx-click]")
      await host.until(`!!document.querySelector("#again")`, "the old room to end", 20000)
      await host.click("#again")
    }
    await host.until(`!!document.querySelector("#setup")`, "the setup screen")
  }
  await host.type("#gathering_title", "Evening prayer")
  await host.until(`document.querySelector("#preview .heading").innerText === "Evening prayer"`, "the preview to follow")
  await shot(host, "1-setup")
  await host.click("#new-gathering [type=submit]")

  // The browser has allowed the microphone, so the level shows by itself.
  await host.until(`document.querySelector("[data-role=sample]")?.hidden === false`, "the sound check")
  await host.until(`document.querySelector("[data-role=level]").style.length > 0 || document.querySelector("[data-role=level] *")`, "the level")
  await shot(host, "2-studio")
  const room = await host.eval(`document.querySelector("#view-as-listener").getAttribute("href")`)
  await guest.goto(base + room)
  await guest.until(`!!document.querySelector("#waiting")`, "the waiting room")
  say("the guest waits, the host checks their sound")

  await host.click("[data-role=start]")
  await host.until(`!!document.querySelector("#elapsed-timer")`, "the bar to turn red", 15000)
  await shot(host, "3-live")
  await guest.until(`document.querySelector("#stage")?.dataset.state === "playing"`, "the guest to hear it", 30000)
  await shot(guest, "4-guest-live")
  say("live, and the guest hears it without touching anything")

  await sleep(4000)
  line.cut()
  await host.until(`document.documentElement.hasAttribute("data-lost")`, "the host to be told", 12000)
  await shot(host, "5-host-lost")
  await guest.until(`!!document.querySelector("#host-away")`, "the guest to be told", 12000)
  await shot(guest, "6-guest-host-away")
  await sleep(6000)
  line.mend()
  await host.until(`!document.documentElement.hasAttribute("data-lost")`, "the line to come back", 20000)
  await guest.until(`!document.querySelector("#host-away")`, "the guest to be told it is back", 10000)
  check(await host.eval(`!!document.querySelector("#elapsed-timer")`), "the connection dropped and came back, and the room is still on the air")
  await guest.until(`document.querySelector("#stage")?.dataset.state === "playing"`, "the guest to hear it again", 20000)

  await sleep(5000)
  await host.click("#end-gathering")
  await host.until(`document.querySelector("#end-room").open`, "the question")
  await sleep(200)
  await shot(host, "7-end")
  const onAir = seconds(await host.text("#elapsed-timer"))
  await host.click("#end-room .btn-primary")
  await host.until(`!!document.querySelector("#ending")`, "the bar to say it is finishing", 3000)
  await shot(host, "8-finishing")
  await guest.until(`!!document.querySelector("#last-words")`, "the last words", 20000)
  await shot(guest, "9-guest-last-words")
  await host.until(`!!document.querySelector("#summary")`, "the summary", 20000)
  say("ended: the host sees how it went, the guest hears the last words")
  await guest.until(`!!document.querySelector("#ended")`, "the guest to hear it out", 32000)
  await host.until(`!!document.querySelector("#summary-replay")`, "the recording", 60000)
  await shot(host, "10-summary")
  await shot(guest, "11-guest-ended")

  const recorded = async () => seconds(await host.eval(`document.querySelector("#summary-replay [data-idle]").dataset.idle`))
  let kept = await recorded()
  check(Math.abs(kept - onAir) <= 2, `${onAir} seconds on the air, ${kept} seconds recorded`)

  // The same room, carried by an encoder. Nobody asks it for its last second:
  // the server hangs up on it and writes down what has arrived.
  await host.click("#again")
  await host.click("#new-gathering [type=submit]")
  await host.until(`!!document.querySelector("#stream-key-copy code")`, "the stream key")
  const [server, key] = await host.eval(`["#server-url-copy", "#stream-key-copy"].map(at => document.querySelector(at + " code").textContent.trim())`)
  const encoder = spawn("ffmpeg", ["-loglevel", "error", "-re", "-f", "lavfi", "-i", "sine=frequency=440", "-c:a", "aac", "-b:a", "64k", "-ar", "48000", "-f", "flv", `${server}/${key}`], {stdio: "ignore"})
  try {
    await host.until(`!!document.querySelector("#elapsed-timer")`, "the encoder to be heard", 20000)
    await host.until(`document.querySelector("[data-role=elsewhere]").hidden === false`, "the panel to say the sound comes from elsewhere")
    check(await host.eval(`document.querySelector("#browser-broadcast [data-role=start]").offsetParent === null`), "an encoder is live, and the page's own microphone stands aside")
    await sleep(10000)
    const sent = seconds(await host.text("#elapsed-timer"))
    await host.click("#end-gathering")
    await host.click("#end-room .btn-primary")
    await host.until(`!!document.querySelector("#summary-replay")`, "the encoder's recording", 60000)
    kept = await recorded()
    check(kept >= sent - 1, `${sent} seconds sent by the encoder, ${kept} seconds recorded`)
  } finally {
    encoder.kill()
  }

  // While the line is cut the browser says so itself; that is the test.
  const errors = pages.flatMap(page => page.errors).filter(e => !/ERR_(EMPTY_RESPONSE|CONNECTION|SOCKET)|WebSocket connection/.test(e))
    // Asked for before the first four seconds were written; it asks again.
    .filter(e => !/404.*index\.m3u8/.test(e))
  check(errors.length === 0, errors.length ? errors.join("\n") : "no console errors")
} catch (error) {
  console.error(`FAILED ${error.message}`)
  for (const page of pages) await page.picture(join(out, `failed-${page.label}.png`)).catch(() => {})
  console.error(pages.flatMap(page => page.errors).join("\n"))
  process.exitCode = 1
} finally {
  await browser.close()
  line.close()
}
