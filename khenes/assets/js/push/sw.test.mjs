// The service worker, run without a browser. What only a browser can show is in
// scripts/browser/pwa.mjs.
import test from "node:test"
import assert from "node:assert/strict"
import {createHash} from "node:crypto"
import {readFileSync} from "node:fs"
import vm from "node:vm"
import {bytes, sameKey} from "./keys.mjs"

const source = readFileSync("priv/static/sw.js", "utf8")

function worker({pages = [], agent = "Chrome/140", network = async () => new Response("fresh"), have = {}} = {}) {
  const handlers = {}
  const store = new Map(Object.entries(have).map(([path, text]) => [`https://khenes.example${path}`, new Response(text)]))
  const cache = {
    addAll: async paths => paths.forEach(path => store.set(`https://khenes.example${path}`, new Response(path))),
    match: async key => store.get(key.url ?? `https://khenes.example${key}`)?.clone(),
    put: async (request, response) => store.set(request.url, response),
    keys: async () => [...store.keys()].map(url => ({url})),
    delete: async request => store.delete(request.url),
  }
  const shown = []
  const opened = []
  const fetched = []
  const self = {
    addEventListener: (type, fn) => (handlers[type] = fn),
    skipWaiting: async () => {},
    location: {origin: "https://khenes.example"},
    registration: {
      showNotification: async (title, options) => shown.push({title, ...options}),
      pushManager: {subscribe: async options => ({endpoint: "new", options})},
    },
    clients: {matchAll: async () => pages, openWindow: async path => opened.push(path), claim: async () => {}},
    navigator: {},
  }
  vm.runInNewContext(source, {
    self, URL, Response, Date, Math, JSON, console,
    navigator: {userAgent: agent},
    caches: {open: async () => cache, match: cache.match, keys: async () => ["khenes-0", /const CACHE = "(.+)"/.exec(source)[1]], delete: async name => opened.push(`forgot ${name}`)},
    fetch: async (...args) => (fetched.push(args), network(...args)),
  })
  const fire = async (type, event) => {
    let done
    let answer
    handlers[type]({waitUntil: p => (done = p), respondWith: p => (answer = p), ...event})
    await done
    return answer && (await answer).text()
  }
  const ask = (path, {mode = "no-cors", method = "GET", headers = {}} = {}) => {
    const url = path.startsWith("http") ? path : `https://khenes.example${path}`
    return fire("fetch", {request: {url, mode, method, headers: new Headers(headers)}})
  }
  const push = message => fire("push", {data: {json: () => message}})
  return {fire, ask, push, shown, opened, fetched, store}
}

const page = (more = {}) => {
  const said = []
  return {visibilityState: "visible", focused: true, focus: async () => {}, postMessage: message => said.push({...message}), said, ...more}
}

test("a message says when on this phone's clock", async () => {
  const {push, shown} = worker()
  const at = days => {
    const date = new Date()
    date.setDate(date.getDate() + days)
    date.setHours(9, 0, 0, 0)
    return date.toISOString()
  }
  for (const days of [0, 1, 3, 20]) await push({title: "Ada is going live {when}", body: "It starts at {time}", at: at(days), path: "/x"})
  const [today, tomorrow, soon, later] = shown.map(({title}) => title)
  assert.match(today, /^Ada is going live today at 0?9:00/)
  assert.match(tomorrow, /^Ada is going live tomorrow at /)
  assert.match(soon, /^Ada is going live on \p{L}+ at /u)
  assert.match(later, /^Ada is going live on .*\d.* at /)
  assert.match(shown[0].body, /^It starts at 0?9:00/)
})

test("a message carries its button, its picture and its place", async () => {
  const {push, shown} = worker()
  await push({title: "Ada is live", body: "Sunday", path: "/gatherings/1", tag: "gathering:1", icon: "/ada.jpg", action: "Listen"})
  const [{tag, renotify, icon, data, actions}] = shown
  assert.deepEqual([tag, renotify, icon, data.path, actions[0].title], ["gathering:1", true, "/ada.jpg", "/gatherings/1", "Listen"])
})

test("someone looking at Khenes is told by the page, except where that costs the permission", async () => {
  const looking = worker({pages: [page()]})
  await looking.push({title: "Ada is live"})
  assert.equal(looking.shown.length, 0)
  const away = worker({pages: [page({visibilityState: "hidden", focused: false})]})
  await away.push({title: "Ada is live"})
  assert.equal(away.shown.length, 1)
  const iphone = worker({pages: [page()], agent: "Mozilla/5.0 (iPhone) Version/18.0 Mobile/15E148 Safari/604.1"})
  await iphone.push({title: "Ada is live"})
  assert.equal(iphone.shown.length, 1)
})

test("a message nobody can read still shows something", async () => {
  const {fire, shown} = worker()
  await fire("push", {data: null})
  assert.equal(shown[0].title, "Khenes")
})

test("pressing it goes to the open page, whose sound plays on, or opens one", async () => {
  const [behind, front] = [page({focused: false}), page()]
  const press = worker({pages: [behind, front]})
  const notification = {close() {}, data: {path: "/gatherings/1"}}
  await press.fire("notificationclick", {notification})
  assert.deepEqual(front.said, [{go: "/gatherings/1"}])
  assert.deepEqual(behind.said, [])
  assert.deepEqual(press.opened, [])

  const closed = worker()
  await closed.fire("notificationclick", {notification})
  assert.deepEqual(closed.opened, ["/gatherings/1"])
})

test("sound, sockets, forms and other sites are none of its business", async () => {
  const {ask, fetched} = worker()
  await ask("/media/gatherings/1/live.m3u8")
  await ask("/media/gatherings/1/audio_segment_1.m4s")
  await ask("/uploads/a.jpg")
  await ask("/audio/waiting.m4a", {headers: {range: "bytes=0-"}})
  await ask("/users/log-in", {method: "POST", mode: "navigate"})
  await ask("https://elsewhere.example/x.js?vsn=d")
  await ask("/assets/js/app.js")
  assert.deepEqual(fetched, [], "it never answers for the browser")
})

test("without a connection a page says so, and with one it is always the real one", async () => {
  const offline = worker({network: async () => { throw new TypeError("offline") }, have: {"/offline.html": "no connection"}})
  assert.equal(await offline.ask("/feed", {mode: "navigate"}), "no connection")
  const online = worker({have: {"/offline.html": "no connection"}})
  assert.equal(await online.ask("/feed", {mode: "navigate"}), "fresh")
})

test("what has its version in its name is kept, the newest of each", async () => {
  const old = `/assets/js/app-${"a".repeat(32)}.js?vsn=d`
  const fresh = `/assets/js/app-${"b".repeat(32)}.js?vsn=d`
  const other = `/assets/js/hls-${"a".repeat(32)}.js?vsn=d`
  const {ask, fetched, store} = worker()
  for (const path of [old, other, old, fresh, fresh]) await ask(path)
  assert.equal(fetched.length, 3)
  assert.deepEqual([...store.keys()].map(url => new URL(url).pathname.split("/").pop().slice(0, 5)), ["hls-a", "app-b"])
})

test("what is kept for good is named after what is in it", () => {
  const [, list] = /const KEPT = \[(.+)\]/.exec(source)
  const paths = ["/offline.html", ...[...list.matchAll(/"(.+?)"/g)].map(found => found[1])]
  const sum = createHash("sha256")
  for (const path of paths) sum.update(readFileSync(`priv/static${path}`))
  const name = `khenes-${sum.digest("hex").slice(0, 8)}`
  assert.ok(source.includes(`const CACHE = "${name}"`), `one of the kept files changed: CACHE in sw.js should be "${name}"`)
})

test("a page that failed is not kept", async () => {
  const {ask, store} = worker({network: async () => new Response("broken", {status: 502})})
  await ask(`/assets/js/app-${"a".repeat(32)}.js?vsn=d`)
  assert.equal(store.size, 0)
})

test("a new version clears away what the last one kept", async () => {
  const {fire, opened} = worker()
  await fire("activate", {})
  assert.deepEqual(opened, ["forgot khenes-0"])
})

test("a browser that changed its address tells the server, with the old one", async () => {
  const {fire, fetched} = worker()
  await fire("pushsubscriptionchange", {oldSubscription: {endpoint: "old", options: {userVisibleOnly: true}}})
  const [path, {method, body}] = fetched[0]
  assert.deepEqual([path, method, JSON.parse(body).old, JSON.parse(body).subscription.endpoint], ["/push/renew", "POST", "old", "new"])
})

test("keys are compared by what is in them", () => {
  assert.deepEqual([...bytes("-_8")], [251, 255])
  assert.equal(sameKey(bytes("-_8").buffer, bytes("-_8")), true)
  assert.equal(sameKey(bytes("-_8"), bytes("AAA")), false)
  assert.equal(sameKey(null, bytes("AAA")), false)
})
