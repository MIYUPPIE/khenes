// Uses the app the way people do, in a real browser: writes, records, hearts,
// comments, listens while moving about, and comes back. What only exists
// between the server and the browser is checked here and nowhere else. Needs a
// server with the demo content from scripts/demo_seed.exs, and adds to it.
//
//   node scripts/browser/interactions.mjs [base-url]
import {tmpdir} from "node:os"
import {join} from "node:path"
import {launch, signIn, sleep} from "./chrome.mjs"

const [base = "http://localhost:4321"] = process.argv.slice(2)
const browser = await launch()
const [ada, tunde] = [await browser.person(), await browser.person()]
const desk = await ada.page()
desk.label = "ada"
const phone = await tunde.page({width: 390, height: 844})
phone.label = "tunde"

const check = (truth, what) => {
  if (!truth) throw new Error(`not so: ${what}`)
  console.log(`  ${what}`)
}
const step = name => console.log(name)
const at = page => page.eval("location.pathname")
const go = async (page, selector, path) => {
  await page.click(selector)
  await page.until(`location.pathname.startsWith(${JSON.stringify(path)}) && !!document.querySelector("[data-phx-main].phx-connected")`, path)
}
const words = `Written by a robot at ${Date.now()}`

try {
  await signIn(desk, base, "ada@example.com")
  await signIn(phone, base, "tunde@example.com")
  await desk.goto(`${base}/feed`)
  await phone.goto(`${base}/feed`)
  // Nothing should start on its own while this is counting on silence.
  for (const page of [desk, phone]) {
    await page.eval(`(() => { const box = document.querySelector("#pref-autoplay"); if (box.checked) { box.click() } })()`)
  }

  step("A tiding survives leaving the page, and is published once")
  await desk.click("#compose")
  await desk.type("#tiding-body", words)
  await go(desk, '[data-go="live"]', "/gatherings")
  await go(desk, '[data-go="feed"]', "/feed")
  await desk.click("#compose")
  await desk.until(`document.querySelector("#tiding-body")?.value === ${JSON.stringify(words)}`, "the draft")
  check(true, "the draft was still there")
  await desk.click("#tiding-form button[type=submit]")
  await desk.until(`document.querySelector("#posts article")?.innerText.includes(${JSON.stringify(words)})`, "the tiding at the top")
  check(await desk.eval(`!document.querySelector("#tiding-body")`), "it is at the top and the composer closed")
  await desk.click("#compose")
  await desk.until(`document.querySelector("#tiding-body")?.value === ""`, "an empty composer")
  check(true, "the draft is gone")
  await desk.click("#close-composer")

  step("Someone else hears about it without losing their place")
  await phone.until(`!!document.querySelector("#fresh")`, "the button for new posts")
  check(await phone.eval(`!document.querySelector("#posts").innerText.includes(${JSON.stringify(words)})`), "it waits behind a button")
  await phone.eval("scrollTo(0, 1200)")
  await phone.click("#fresh")
  await phone.until(`document.querySelector("#posts article")?.innerText.includes(${JSON.stringify(words)})`, "the new post")
  await phone.until("scrollY < 5", "the top of the page")
  check(true, "pressing it brings the post and goes to the top")

  step("A heart shows at once, and at the other end")
  const post = await desk.eval(`document.querySelector("#posts article").id.replace("post-", "")`)
  const heart = `#heart-${post}`
  const pressed = page => page.eval(`document.querySelector("${heart}").getAttribute("aria-pressed") + document.querySelector("${heart} [data-count]").textContent`)
  await phone.eval("liveSocket.enableLatencySim(1500)")
  await phone.click(heart)
  check(await pressed(phone) === "true1", "it is pressed and counted before the server answers")
  await phone.eval("liveSocket.disableLatencySim()")
  await desk.until(`document.querySelector("${heart} [data-count]").textContent === "1"`, "the count at the other end")
  check(await pressed(desk) === "false1", "the author sees 1, not their own")
  await sleep(1800)
  check(await pressed(phone) === "true1", "it is still counted once when it has")
  await phone.click(heart)
  await desk.until(`document.querySelector("${heart} [data-count]").textContent === ""`, "the count gone again")
  await phone.click(heart)
  await desk.until(`[...document.querySelectorAll("#toasts .toast")].some(t => t.innerText.includes("hearted your post"))`, "the message about it")
  check(true, "the author is told")

  step("A conversation under a post, from both ends")
  await phone.click(`#comment-button-${post}`)
  await phone.until(`!!document.querySelector("#comments[open] form")`, "the comments")
  await phone.type("#comments [name=body]", "From a phone")
  await phone.press("Enter")
  await phone.until(`document.querySelector("#comments").innerText.includes("From a phone")`, "the comment")
  await phone.until(`document.querySelector("#comments [name=body]").value === ""`, "an empty box")
  await desk.click(`#comment-button-${post}`)
  await desk.until(`document.querySelector("#comments").innerText.includes("From a phone")`, "the comment at the other end")
  await desk.type("#comments [name=body]", "From a desk")
  await desk.press("Enter")
  await phone.until(`document.querySelector("#comments").innerText.includes("From a desk")`, "the answer")
  const order = await phone.eval(`[...document.querySelectorAll("#comments [data-comment]")].map(c => c.getBoundingClientRect().top)`)
  check(order.length === 2 && order[0] > order[1], "the latest is at the bottom, by the box")
  check(await desk.eval(`document.querySelector("#comment-button-${post} [data-count]").textContent`) === "2", "the card counts both")
  await desk.press("Escape")
  await phone.eval(`document.querySelector("#comments [data-dialog-close]").click()`)
  await phone.until(`!document.querySelector("#comments[open]")`, "the closed dialog")

  step("A recording plays on while pages change, and the feed comes back as it was")
  await phone.goto(`${base}/feed`)
  const count = () => phone.eval(`document.querySelectorAll("#posts article").length`)
  const first = await count()
  await phone.eval("scrollTo(0, document.documentElement.scrollHeight)")
  await phone.until(`document.querySelectorAll("#posts article").length > ${first}`, "more posts")
  check(true, `it went on from ${first} to ${await count()} posts by itself`)
  await phone.click("#posts [data-track] [data-play]")
  const playing = `document.querySelector("[data-dock=player]")?.dataset.state === "playing" || !!document.querySelector("[data-track][data-state=playing]")`
  await phone.until(playing, "the sound")
  const long = await count()
  const deep = `#posts article:nth-of-type(${long - 2})`
  const target = await phone.eval(`document.querySelector("${deep}").id`)
  await phone.eval(`document.querySelector("${deep}").scrollIntoView({block: "center"})`)
  const before = await phone.eval("scrollY")
  await sleep(300)
  await go(phone, `${deep} a[href^="/posts/"]`, "/posts/")
  check(await phone.eval(playing), "the sound went on")
  check(await phone.eval(`!document.querySelector("[data-dock=player]").hidden`), "the player is in the dock")
  await phone.eval("history.back()")
  await phone.until(`location.pathname === "/feed" && document.querySelectorAll("#posts article").length >= ${long}`, "the feed as long as it was")
  await phone.until(`(() => { const r = document.getElementById("${target}")?.getBoundingClientRect(); return r && r.top < innerHeight && r.bottom > 0 })()`, "the same post on the screen")
  check(true, `back at the same post (${before} and ${await phone.eval("scrollY")} px down)`)
  check(await phone.eval(playing), "the sound still went on")

  step("A dropped connection takes nothing away")
  const drop = async page => {
    await page.eval("liveSocket.disconnect()")
    await page.until(`!document.querySelector("[data-phx-main].phx-connected")`, "the line to drop")
    await page.eval("liveSocket.connect()")
    await page.until(`!!document.querySelector("[data-phx-main].phx-connected")`, "the line to come back")
    await sleep(500)
  }
  await phone.click("#compose")
  await phone.type("#tiding-body", "Half a thought")
  await phone.eval(`document.querySelector("#tiding-body").blur()`)
  await phone.eval(`document.getElementById("${target}").scrollIntoView({block: "center"})`)
  await drop(phone)
  check(await phone.eval(`document.querySelector("#tiding-body")?.value`) === "Half a thought", "the words are still in the open form")
  check(await count() >= long, "the feed is as long as it was")
  check(await phone.eval(`(() => { const r = document.getElementById("${target}").getBoundingClientRect(); return r.top < innerHeight && r.bottom > 0 })()`), "the same post is on the screen")
  check(await phone.eval(playing), "the sound goes on")
  await phone.eval(`(() => { const t = document.querySelector("#tiding-body"); t.value = ""; t.dispatchEvent(new Event("input", {bubbles: true})) })()`)
  await phone.click("#close-composer")

  step("Voice: record, lose the line, listen back, publish")
  await desk.goto(`${base}/feed`)
  await desk.click("#compose-voice")
  await desk.click('[data-rec="start"]')
  await desk.until(`!document.querySelector('[data-rec="live"]').hidden`, "the recorder")
  await sleep(1300)
  await drop(desk)
  check(await desk.eval(`!document.querySelector('[data-rec="live"]').hidden`), "it goes on recording without a line")
  await sleep(1300)
  await desk.click('[data-rec="stop"]')
  await desk.until(`!!document.querySelector("#voice-title")`, "the review")
  await drop(desk)
  await desk.until(`!!document.querySelector("#voice-title")`, "the review again")
  await desk.type("#voice-title", "A robot clears its throat")
  await desk.until(`!document.querySelector("#voice-form button[type=submit]").disabled`, "the upload")
  await desk.click("#voice-form button[type=submit]")
  await desk.until(`document.querySelector("#posts article")?.innerText.includes("A robot clears its throat")`, "the recording in the feed")
  check(await desk.eval(`!!document.querySelector("#posts article .wave svg path")`), "it is in the feed, with its shape")

  step("Its page: play, move, and stop halfway")
  await go(desk, '#posts article a[href^="/posts/"]', "/posts/")
  await desk.click("#stage [data-play]")
  await desk.until(`document.querySelector("#stage").dataset.state === "playing"`, "the sound")
  check(await desk.eval(`document.querySelector("[data-dock=player]").hidden`), "the dock keeps out of the way of the big player")
  await desk.click("#stage [data-rate]")
  await desk.until(`document.querySelector("#stage [data-rate]").textContent !== "1×"`, "another speed")
  check(true, "speed changes")
  await desk.eval(`(() => { const b = document.querySelector("#stage [data-rate]"); while (b.textContent !== "1×") b.click() })()`)

  step("Deleting asks first")
  const mine = await at(desk)
  await desk.click("#delete")
  await desk.until(`!!document.querySelector("#delete-post[open]")`, "the question")
  await desk.eval(`[...document.querySelectorAll("#delete-post button")].at(-1).click()`)
  await desk.until(`location.pathname === "/feed"`, "the feed")
  check(await desk.eval(`fetch("${mine}").then(r => r.status)`) === 404, "the recording is gone")
  await desk.click(`#menu-${post} summary`)
  await desk.click(`#delete-${post}`)
  await desk.until(`!!document.querySelector("#delete-post[open]")`, "the question")
  await desk.eval(`[...document.querySelectorAll("#delete-post button")].at(-1).click()`)
  await desk.until(`!document.getElementById("post-${post}")`, "the tiding gone")
  await phone.until(`!document.getElementById("post-${post}")`, "the tiding gone at the other end")
  check(true, "the tiding left both feeds")

  // The line was cut on purpose. In dev the server's own log shows up here too,
  // and enotconn is the server noticing. LiveView notes the upload that was cut
  // off as well; that it was sent again is checked above.
  const cut = /404|no connection|enotconn|Failed to push file progress/
  step("A Gathering is planned, looked forward to, and called off")
  await desk.goto(`${base}/gatherings/new`)
  // The studio of an earlier run.
  if (await desk.eval(`!!document.querySelector("#studio #discard")`)) await desk.click("#discard")
  await desk.goto(`${base}/gatherings/new?when=later`)
  const title = `Planned by a robot at ${Date.now()}`
  await desk.type("#gathering_title", title)
  await desk.eval(`(() => {
    const field = document.querySelector("#gathering_local_time")
    const at = new Date(Date.now() + 2 * 86_400_000)
    at.setHours(19, 30, 0, 0)
    const two = n => String(n).padStart(2, "0")
    field.value = \`\${at.getFullYear()}-\${two(at.getMonth() + 1)}-\${two(at.getDate())}T19:30\`
    field.dispatchEvent(new Event("input", {bubbles: true}))
  })()`)
  await desk.until(`document.querySelector("#preview .heading").innerText === ${JSON.stringify(title)}`, "the preview")
  await phone.goto(`${base}/gatherings`)
  await desk.click("#new-gathering [type=submit]")
  await desk.until(`!!document.querySelector("#plan #open-studio")`, "the plan's own page")
  check(/7:30\sPM|19:30/.test(await desk.text("#room-status")), "it is planned for half past seven on the host's clock")
  await phone.until(`document.querySelector("#coming-up")?.innerText.includes(${JSON.stringify(title)})`, "it to be listed")
  await phone.until(`document.querySelector("#toasts").innerText.includes("is going live")`, "the news")
  check(true, "someone who clings to the host is told, and sees it listed without reloading")
  const planned = await desk.eval("location.pathname.split('/').pop()")
  await phone.click(`#remind-${planned}`)
  await desk.until(`document.querySelector("#going")?.innerText.includes("1")`, "the host to see them coming")
  check(true, "they want to be reminded, and the host sees one more going")
  await desk.click("#ask-call-off")
  await desk.click("#call-off-all")
  await desk.until(`document.querySelector("#room-status").innerText.includes("Called off")`, "it to be off")
  await phone.until(`!document.querySelector("#plan-${planned}")`, "it to leave the list")
  check(true, "called off, and gone from the list")

  const errors = [...desk.errors, ...phone.errors].filter(e => !cut.test(e))
  check(errors.length === 0, `no console errors ${errors.map(e => e.slice(0, 400)).join("\n")}`)
  console.log("all of it works")
} catch (error) {
  console.error(`FAILED: ${error.message}`)
  console.error([...desk.errors, ...phone.errors].map(e => e.slice(0, 400)).join("\n"))
  await desk.picture(join(tmpdir(), "khenes-desk.png"), {full: false}).catch(() => {})
  await phone.picture(join(tmpdir(), "khenes-phone.png"), {full: false}).catch(() => {})
  process.exitCode = 1
} finally {
  await browser.close()
}
