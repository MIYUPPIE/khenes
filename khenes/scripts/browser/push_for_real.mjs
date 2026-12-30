// A reminder all the way: the server's clock notices that a planned Gathering is
// about to begin, encrypts a message, Google's push service takes it and brings it
// to a real Chrome, whose service worker can read it and shows it. Nothing here
// is played by a stand-in, so it needs the internet; run it before a release that
// touches Khenes.Push or sw.js, not on every commit.
//
//   DEV_DB=khenes_design node scripts/browser/push_for_real.mjs [base-url]
//
// Needs a server on localhost with the demo content from scripts/demo_seed.exs.
import {execFileSync} from "node:child_process"
import {launch, signIn} from "./chrome.mjs"

const [base = "http://localhost:4321"] = process.argv.slice(2)
const {DEV_DB = "khenes_design"} = process.env
const sql = text => execFileSync("psql", ["-h", "localhost", "-U", "postgres", "-d", DEV_DB, "-Atqc", text], {
  env: {...process.env, PGPASSWORD: process.env.PGPASSWORD ?? "postgres"},
}).toString().trim()
const began = Date.now()
const say = text => console.log(`${((Date.now() - began) / 1000).toFixed(1).padStart(5)}s  ${text}`)

const browser = await launch()
const people = "(select id from users where email = 'ada@example.com')"
let plan
try {
  const page = await browser.owner.page({width: 390, height: 844})
  await page.browser("Browser.grantPermissions", {permissions: ["notifications"], origin: base})
  await signIn(page, base, "ada@example.com")
  await page.goto(`${base}/notifications`)
  await page.eval("navigator.serviceWorker.ready.then(() => true)")
  await page.click("#push [data-push-on]")
  await page.until(`document.documentElement.dataset.push === "on"`, "Chrome to subscribe with Google", 60_000)
  say(`subscribed at ${await page.eval(`navigator.serviceWorker.ready.then(r => r.pushManager.getSubscription()).then(s => new URL(s.endpoint).host)`)}`)

  plan = sql(`insert into gatherings (id, user_id, title, status, stream_key, scheduled_for, local_time, time_zone, inserted_at, updated_at)
    select gen_random_uuid(), id, 'Push for real', 'scheduled', 'push${Date.now()}', now() + interval '12 minutes', now(), 'Africa/Lagos', now(), now()
    from users where email = 'mira@example.com' returning id`)
  sql(`insert into gathering_reminders (id, gathering_id, user_id, inserted_at) values (gen_random_uuid(), '${plan}', ${people}, now())`)
  await page.hide()
  say("a reminder is due; waiting for the server to notice, at most a minute")
  const [{title, body}] = await page.until(`navigator.serviceWorker.getRegistration().then(r => r.getNotifications()).then(all => all.length && all.map(({title, body}) => ({title, body})))`, "the notification", 80_000)
  if (!/^Push for real starts at \d/.test(title)) throw new Error(`it says something else: ${title}`)
  say(`on the screen: "${title}" / "${body}"`)
} catch (error) {
  console.error(`FAILED ${error.message}`)
  process.exitCode = 1
} finally {
  if (plan) sql(`delete from gatherings where id = '${plan}'`)
  sql(`delete from push_subscriptions where user_id = ${people}`)
  await browser.close()
}
