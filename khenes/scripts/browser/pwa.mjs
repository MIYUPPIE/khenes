// Khenes as an app, checked by the browser that has to accept it:
//
//   Chrome finds nothing that keeps it from being installed,
//   it opens without a connection and comes back by itself,
//   a push message is shown with the time on this phone's clock, pressing it goes
//   to the room without starting the page over,
//   a member and a visitor are reminded of a planned Gathering,
//   and an iPhone is told the way it needs.
//
//   node scripts/browser/pwa.mjs [base-url]
//
// Needs a server with the demo content from scripts/demo_seed.exs. The push
// service itself belongs to Google; its part is played here by Chrome's own test
// interface. (Khenes.PushTest reads what the server sends.)
import {launch, signIn, sleep} from "./chrome.mjs"

const [base = "http://localhost:4321"] = process.argv.slice(2)
const check = (truth, text) => {
  if (!truth) throw new Error(`not so: ${text}`)
  console.log(`  ${text}`)
}
const step = name => console.log(name)
const browser = await launch({flags: [`--unsafely-treat-insecure-origin-as-secure=${base}`]})
const pages = []
const open = async (person, label, options) => {
  const page = await person.page({width: 390, height: 844, ...options})
  page.label = label
  pages.push(page)
  return page
}
// Subscriptions as a browser gives and keeps them, without a push service behind.
const standIn = `(() => {
  const text = bytes => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")
  const random = n => text(crypto.getRandomValues(new Uint8Array(n)))
  const whole = kept => kept && {
    endpoint: kept.json.endpoint, options: {applicationServerKey: new Uint8Array(kept.key)}, toJSON: () => kept.json,
    unsubscribe: async () => localStorage.removeItem("stand-in"),
  }
  PushManager.prototype.getSubscription = async () => whole(JSON.parse(localStorage.getItem("stand-in")))
  PushManager.prototype.subscribe = async ({applicationServerKey}) => {
    const pair = await crypto.subtle.generateKey({name: "ECDH", namedCurve: "P-256"}, true, ["deriveBits"])
    const p256dh = text(new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey)))
    const json = {endpoint: "https://fcm.googleapis.com/fcm/send/" + random(16), expirationTime: null, keys: {p256dh, auth: random(16)}}
    const kept = {json, key: [...applicationServerKey]}
    localStorage.setItem("stand-in", JSON.stringify(kept))
    return whole(kept)
  }
})()`

try {
  step("An app that can be installed")
  const member = await browser.person()
  const page = await open(member, "member")
  await page.call("Page.addScriptToEvaluateOnNewDocument", {source: standIn})
  await signIn(page, base, "ada@example.com")
  await page.goto(`${base}/feed`)
  await page.eval("navigator.serviceWorker.ready.then(() => true)")
  await page.until("!!navigator.serviceWorker.controller", "the service worker to take over")
  const {errors: manifestErrors, data} = await page.call("Page.getAppManifest")
  check(manifestErrors.length === 0, "the manifest has no mistakes")
  // A private window can never install anything; every other reason is ours.
  const {installabilityErrors} = await page.call("Page.getInstallabilityErrors")
  const reasons = installabilityErrors.map(e => e.errorId).filter(id => id !== "in-incognito")
  check(reasons.length === 0, `nothing keeps it from being installed ${reasons}`)
  const manifest = JSON.parse(data)
  const sizes = await page.eval(`Promise.all(${JSON.stringify([...manifest.icons, ...manifest.screenshots])}.map(async ({src, sizes}) => {
    const image = new Image()
    image.src = src
    await image.decode().catch(() => {})
    return [src, sizes, image.naturalWidth + "x" + image.naturalHeight]
  }))`)
  check(sizes.every(([, said, is]) => said === is), `every picture in it exists in its size ${sizes.filter(([, a, b]) => a !== b)}`)
  for (const {url} of manifest.shortcuts) check(await page.eval(`fetch(${JSON.stringify(url)}).then(r => r.ok)`), `the shortcut ${url} leads somewhere`)

  step("A push message")
  const worker = await page.worker()
  // Not the one listening.mjs may be busy with at the same time.
  const plan = await page.eval(`[...document.querySelectorAll("#coming-up [id^=plan-]")].find(row => !/Listening test|Push for real/.test(row.innerText) && row.querySelector("[data-remind]")).id.replace("plan-", "")`)
  await page.call("Browser.grantPermissions", {permissions: ["notifications"], origin: base}).catch(() => {})
  await page.browser("Browser.grantPermissions", {permissions: ["notifications"], origin: base})
  // Someone is looking at another page.
  await page.call("Emulation.setFocusEmulationEnabled", {enabled: false})
  const at = new Date(Date.now() + 86_400_000)
  at.setHours(9, 0, 0, 0)
  const send = message => page.push(base, JSON.stringify(message))
  await page.hide()
  await send({title: "Mira Hassan is going live {when}", body: "How the market sounded", at: at.toISOString(), path: `/gatherings/${plan}`, tag: `gathering:${plan}`, action: "Listen"})
  const shown = await worker.until(`self.registration.getNotifications().then(all => all.length && all.map(n => ({title: n.title, body: n.body, path: n.data.path})))`)
  check(shown.length === 1 && /going live tomorrow at 0?9:00/.test(shown[0].title), `it reads: ${shown[0].title}`)
  await page.show()
  await page.eval("window.__sameSheet = true")
  await worker.eval(`go("/gatherings/${plan}")`)
  await page.until(`location.pathname === "/gatherings/${plan}" && !!document.querySelector("[data-phx-main].phx-connected #plan")`, "the room")
  check(await page.eval("window.__sameSheet === true"), "pressing it leads to the room, on the same page, so what plays would play on")

  step("Reminders")
  await page.goto(`${base}/notifications`)
  await page.until(`document.documentElement.dataset.push === "off"`, "the offer to turn it on")
  await page.click("#push [data-push-on]")
  await page.until(`document.documentElement.dataset.push === "on" && document.querySelector("#allow-live").offsetParent !== null`, "the switches")
  check(true, "a member turned it on, and can choose what may ring")
  await page.click("#push [data-push-off]")
  await page.until(`document.documentElement.dataset.push === "off"`, "it to be off")

  const visitor = await open(await browser.person(), "visitor")
  await visitor.call("Page.addScriptToEvaluateOnNewDocument", {source: standIn})
  await visitor.browser("Browser.grantPermissions", {permissions: ["notifications"], origin: base})
  await visitor.goto(`${base}/gatherings/${plan}`)
  await visitor.eval("navigator.serviceWorker.ready.then(() => true)")
  const going = () => visitor.eval(`Number(document.querySelector("#going [data-count]")?.textContent ?? 0)`)
  const before = await going()
  await visitor.click("#remind")
  await visitor.until(`document.querySelector("#remind").getAttribute("aria-pressed") === "true"`, "the visitor's reminder")
  await visitor.until(`Number(document.querySelector("#going [data-count]")?.textContent) === ${before + 1}`, "one more to be going")
  await visitor.goto(`${base}/gatherings`)
  check(await visitor.eval(`document.querySelector("#remind-${plan}").getAttribute("aria-pressed") === "true"`), "a visitor without an account is reminded, and every page knows")
  await visitor.click(`#remind-${plan}`)
  await visitor.until(`document.querySelector("#remind-${plan}").getAttribute("aria-pressed") === "false"`, "it to be taken back")
  check(true, "and can take it back")

  step("An iPhone")
  const iphone = await open(await browser.person(), "iphone")
  await iphone.call("Emulation.setUserAgentOverride", {userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1", platform: "iPhone"})
  await iphone.call("Page.addScriptToEvaluateOnNewDocument", {source: "delete window.PushManager"})
  await iphone.goto(`${base}/gatherings/${plan}`)
  check(await iphone.eval(`document.documentElement.dataset.push === "install"`), "Safari outside the Home Screen cannot be reached yet")
  await iphone.click("#remind")
  await iphone.until(`document.querySelector("#install-ios").open`, "the way to do it")
  await iphone.until(`document.querySelectorAll("link[rel=apple-touch-startup-image]").length === 2`, "the opening picture")
  check(true, "so it is shown how, and has a picture to open with")

  step("No connection")
  await page.goto(`${base}/feed`)
  await page.network(false)
  await page.eval("setTimeout(() => location.reload(), 0)")
  await page.until(`document.title.startsWith("No connection")`, "the page that says so")
  check(await page.eval(`document.querySelector("img").naturalWidth > 0`), "it opens and says what is wrong, with its logo")
  await page.network(true)
  await page.until(`!!document.querySelector("[data-phx-main].phx-connected")`, "the feed to come back by itself", 15000)
  check(true, "and comes back by itself")

  const errors = pages.flatMap(p => p.errors).filter(e => !/ERR_INTERNET_DISCONNECTED|ERR_FAILED|WebSocket|Failed to fetch/.test(e))
  check(errors.length === 0, errors.length ? errors.join("\n") : "no console errors")
} catch (error) {
  console.error(`FAILED ${error.message}`)
  console.error(pages.flatMap(p => p.errors).join("\n"))
  process.exitCode = 1
} finally {
  await browser.close()
}
