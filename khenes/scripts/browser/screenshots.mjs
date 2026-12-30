// Takes a picture of every screen at phone and desktop width, light and dark,
// and fails on console errors or sideways scrolling. Needs a server with the
// demo content from scripts/demo_seed.exs.
//
//   node scripts/browser/screenshots.mjs [base-url] [out-dir] [name ...]
import {mkdirSync} from "node:fs"
import {join} from "node:path"
import {launch, signIn} from "./chrome.mjs"

const [base = "http://localhost:4321", out = "tmp/screens", ...only] = process.argv.slice(2)
mkdirSync(out, {recursive: true})

const browser = await launch()
const [guest, member] = [await browser.person(), await browser.person()]

const scout = await member.page()
await signIn(scout, base, "ada@example.com")
const first = async (path, selector) => {
  await scout.goto(base + path)
  return scout.eval(`document.querySelector(${JSON.stringify(selector)})?.getAttribute("href")`)
}
const room = await first("/gatherings", '#rooms a[href^="/gatherings/"]')
const plan = await first("/gatherings", '#coming-up a[href^="/gatherings/"]')
const me = await first("/feed", 'nav a[href^="/profile/"]')
const post = await first(me, 'a[href^="/posts/"]')

const screens = [
  [guest, "home", "/"], [guest, "login", "/users/log-in"], [guest, "register", "/users/register"],
  [guest, "guest-feed", "/feed"],
  [member, "feed", "/feed"], [member, "live", "/gatherings"], [member, "room", room],
  [member, "plan", plan], [guest, "guest-plan", plan], [member, "later", "/gatherings/new?when=later"],
  [member, "studio", "/gatherings/new"], [member, "profile", me], [member, "clingers", `${me}/clingers`],
  [member, "post", post], [member, "alerts", "/notifications"], [member, "settings", "/users/settings"],
].filter(([, name, path]) => path && (!only.length || only.includes(name)))

const problems = []
await Promise.all([390, 1280].flatMap(width => ["light", "dark"].map(async scheme => {
  for (const [person, name, path] of screens) {
    const page = await person.page({width, height: width < 600 ? 844 : 800, scheme})
    page.label = `${name} ${width} ${scheme}`
    await page.goto(base + path)
    await page.eval("document.fonts.ready.then(() => true)")
    const over = await page.overflow()
    if (over > 0) problems.push(`${page.label}: scrolls sideways by ${over}px`)
    for (const src of await page.eval(`[...document.images].filter(i => i.complete && i.currentSrc && !i.naturalWidth).map(i => i.currentSrc)`)) {
      problems.push(`${page.label}: no picture at ${src}`)
    }
    await page.picture(join(out, `${name}-${width}-${scheme}.png`))
    problems.push(...page.errors)
    await page.close()
  }
})))

await browser.close()
console.log(problems.length ? [...new Set(problems)].join("\n") : `${screens.length * 4} pictures, none of them with a broken image, no console errors, no sideways scrolling`)
process.exit(problems.length ? 1 : 0)
