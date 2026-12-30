// Listening with the phone in a pocket, as far as a computer can stand in for
// one: Chrome with a phone's screen, the page hidden, and a connection that really
// goes away. Fails when the sound stops for good at any point.
//
//   someone waits for a planned Gathering, puts the phone away, and it starts,
//   the connection is gone for longer than what was buffered, and comes back,
//   LiveView wants to start the page over in the middle of it,
//   the lock screen's own buttons pause it and go on.
//
//   node scripts/browser/listening.mjs [base-url]
//
// Needs a server with the demo content from scripts/demo_seed.exs, its database in
// DEV_DB and its RTMP_PORT, and ffmpeg. What it cannot show is what iOS does with
// a locked screen: for that see "On a real phone" in the README. A host whose
// connection drops is in studio.mjs.
import {execFileSync, spawn} from "node:child_process"
import {launch, signIn, sleep} from "./chrome.mjs"

const [base = "http://localhost:4321"] = process.argv.slice(2)
const {DEV_DB = "khenes_design", RTMP_PORT = "19351"} = process.env
const began = Date.now()
const say = text => console.log(`${((Date.now() - began) / 1000).toFixed(1).padStart(5)}s  ${text}`)
const check = (truth, text) => {
  if (!truth) throw new Error(`not so: ${text}`)
  say(text)
}

const key = `listening${Date.now()}`
const sql = text => execFileSync("psql", ["-h", "localhost", "-U", "postgres", "-d", DEV_DB, "-Atqc", text], {
  env: {...process.env, PGPASSWORD: process.env.PGPASSWORD ?? "postgres"},
}).toString().trim()

// Planned for in ten minutes, so its page is a waiting room.
const id = sql(`insert into gatherings (id, user_id, title, status, stream_key, scheduled_for, local_time, time_zone, reminded_at, inserted_at, updated_at)
  select gen_random_uuid(), id, 'Listening test', 'scheduled', '${key}', now() + interval '10 minutes', now() + interval '70 minutes', 'Africa/Lagos', now(), now(), now()
  from users where email = 'mira@example.com' returning id`)

const encoder = () => spawn("ffmpeg", ["-loglevel", "error", "-re", "-f", "lavfi", "-i", "sine=frequency=330", "-c:a", "aac", "-b:a", "64k", "-ar", "48000", "-f", "flv",
  `rtmp://127.0.0.1:${RTMP_PORT}/live/${key}`], {stdio: "ignore"})

// Chrome's own rules for pages in the background stay on: they are the test.
const browser = await launch({background: true})
let sound = null
let page
try {
  page = await (await browser.person()).page({width: 390, height: 844})
  page.label = "phone"
  await signIn(page, base, "ada@example.com")
  // What the player and the lock screen say, looked at from outside.
  const state = () => page.eval(`(() => {
    const {track, status, hold} = window.khenes.player.state
    return {track: track?.id, status, hold, playback: navigator.mediaSession.playbackState, title: navigator.mediaSession.metadata?.title, album: navigator.mediaSession.metadata?.album, hidden: document.hidden}
  })()`)
  const until = async (what, wanted, seconds) => {
    const end = Date.now() + seconds * 1000
    for (;;) {
      const now = await state()
      if (wanted(now)) return now
      if (Date.now() > end) throw new Error(`timed out waiting for ${what}: ${JSON.stringify(now)}`)
      await sleep(100)
    }
  }
  const live = now => now.status === "playing" && !now.hold

  await page.goto(`${base}/gatherings/${id}`)
  await page.eval("window.__sameSheet = true")
  await page.click("#waiting [data-play]")
  let now = await until("the tone", s => s.hold === "start" && s.status === "playing", 5)
  check(now.playback === "playing" && now.title === "Listening test" && now.album.startsWith("Starts soon"), "waiting with the tone, and the lock screen says for what")

  await page.hide()
  check((await state()).hidden, "the phone is put away")
  await sleep(3000)

  sound = encoder()
  now = await until("the room to start", live, 25)
  check(now.hidden && now.album === "Live on Khenes", "it started by itself, with nobody touching anything")

  await sleep(4000)
  await page.call("Network.enable")
  const offline = on => page.call("Network.emulateNetworkConditions", {offline: on, latency: 0, downloadThroughput: -1, uploadThroughput: -1})
  await offline(true)
  say("into the tunnel")
  now = await until("the tone to take over", s => s.hold === "line" && s.status === "playing", 45)
  check(now.playback === "playing", "the sound ran out and the tone keeps the phone awake")
  // What LiveView does on a line this bad. Before, this ended it.
  await page.eval("window.liveSocket.reloadWithJitter(window.liveSocket.main)")
  await offline(false)
  now = await until("the room to be back", live, 30)
  check(await page.eval("window.__sameSheet === true"), "out of the tunnel: the room is back, on the same page")

  await page.eval("window.khenes.phone('pause')")
  now = await until("a pause", s => s.status === "paused", 3)
  check(now.playback === "paused", "paused from the lock screen")
  await sleep(1500)
  await page.eval("window.khenes.phone('play')")
  await until("it to go on", live, 15)
  const before = await page.eval("window.khenes.audio.currentTime")
  await sleep(2000)
  check((await page.eval("window.khenes.audio.currentTime")) > before + 1, "and played on from there")

  const errors = page.errors.filter(e => !/ERR_INTERNET_DISCONNECTED|ERR_NETWORK|WebSocket|404.*live\.m3u8|Failed to fetch/.test(e))
  check(errors.length === 0, errors.length ? errors.join("\n") : "no console errors")
} catch (error) {
  console.error(`FAILED ${error.message}`)
  console.error(page?.errors.join("\n"))
  process.exitCode = 1
} finally {
  sound?.kill()
  await browser.close()
  sql(`delete from gatherings where stream_key = '${key}' and status = 'scheduled'`)
}
