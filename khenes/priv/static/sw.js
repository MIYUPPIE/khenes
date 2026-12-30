// Khenes when no page is open, and when there is no connection.
//
//   * shows what the server pushes (Khenes.Push describes a message), and brings
//     people to it without starting the page over, which would stop what plays
//   * keeps what every page is made of, so the app opens fast and, offline, says so
//
// It keeps its hands off sound: a live playlist must never come from a cache, and
// phones play a recording in pieces, which only the browser itself does right.
// Named after what is in KEPT, so that a phone throws the old ones away when one of
// them changes. sw.test.mjs says what it should be.
const CACHE = "khenes-8db8d0c0"
const OFFLINE = "/offline.html"
const KEPT = [OFFLINE, "/audio/waiting.m4a", "/images/logo.svg", "/images/icons/icon-192.png"]

self.addEventListener("install", event => {
  event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(KEPT)).then(() => self.skipWaiting()))
})

self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    for (const name of await caches.keys()) if (name !== CACHE) await caches.delete(name)
    // The page is asked for while this wakes up, not after.
    await self.registration.navigationPreload?.enable()
    await self.clients.claim()
  })())
})

// ── What is kept ─────────────────────────────────────────────────────

self.addEventListener("fetch", event => {
  const {request} = event
  const url = new URL(request.url)
  if (request.method !== "GET" || url.origin !== self.location.origin || request.headers.has("range")) return

  if (request.mode === "navigate") return event.respondWith(page(event))
  // Their names change when they do ("app-3f2a….js?vsn=d"), so a kept one is right.
  if (url.searchParams.get("vsn") === "d") return event.respondWith(kept(request, url))
  if (KEPT.includes(url.pathname) || url.pathname.startsWith("/fonts/")) return event.respondWith(kept(request, url))
})

async function page(event) {
  try {
    return (await event.preloadResponse) ?? (await fetch(event.request))
  } catch {
    return (await caches.match(OFFLINE)) ?? Response.error()
  }
}

const stem = path => path.replace(/-[0-9a-f]{32}(?=\.)/, "")

async function kept(request, url) {
  const cache = await caches.open(CACHE)
  const have = await cache.match(request)
  if (have) return have
  const response = await fetch(request)
  if (response.status === 200) {
    // Only the newest of each.
    for (const old of await cache.keys()) {
      const {pathname} = new URL(old.url)
      if (pathname !== url.pathname && stem(pathname) === stem(url.pathname)) await cache.delete(old)
    }
    await cache.put(request, response.clone())
  }
  return response
}

// ── What the server says ─────────────────────────────────────────────

// On this phone's own clock: "today at 9:00 AM", "on Sunday at 9:00 AM".
function when(at, now = new Date()) {
  const midnight = date => new Date(date.getFullYear(), date.getMonth(), date.getDate())
  const days = Math.round((midnight(at) - midnight(now)) / 86_400_000)
  const day =
    days === 0 ? "today"
    : days === 1 ? "tomorrow"
    : days > 1 && days < 7 ? `on ${at.toLocaleDateString([], {weekday: "long"})}`
    : `on ${at.toLocaleDateString([], {day: "numeric", month: "long"})}`
  return `${day} at ${time(at)}`
}
const time = at => at.toLocaleTimeString([], {hour: "numeric", minute: "2-digit"})

const fill = (text, at) => (at ? text.replaceAll("{when}", when(at)).replaceAll("{time}", time(at)) : text)

// Safari takes the permission away from an app that is told something and shows
// nothing. Others leave it to us, and an open page says it itself.
const mustShow = () => /Safari/.test(navigator.userAgent) && !/Chrom|Android/.test(navigator.userAgent)

self.addEventListener("push", event => {
  let message
  try {
    message = event.data.json()
  } catch {
    message = {title: "Khenes", body: "Something is happening on Khenes.", path: "/"}
  }
  event.waitUntil(show(message))
})

async function show({title, body, at, path, tag, icon, action}) {
  const open = await self.clients.matchAll({type: "window", includeUncontrolled: true})
  if (!mustShow() && open.some(client => client.visibilityState === "visible" && client.focused)) return
  const moment = at ? new Date(at) : null
  await self.registration.showNotification(fill(title, moment), {
    body: fill(body ?? "", moment),
    tag,
    // The same thing changed, which is worth hearing again.
    renotify: Boolean(tag),
    icon: icon ?? "/images/icons/icon-192.png",
    badge: "/images/icons/badge.png",
    data: {path: path ?? "/"},
    actions: action ? [{action: "open", title: action}] : [],
  })
  await self.navigator.setAppBadge?.().catch(() => {})
}

self.addEventListener("notificationclick", event => {
  event.notification.close()
  event.waitUntil(go(event.notification.data?.path ?? "/"))
})

async function go(path) {
  const open = await self.clients.matchAll({type: "window", includeUncontrolled: true})
  const page = open.find(client => client.focused) ?? open[0]
  if (!page) return self.clients.openWindow(path)
  // The page goes there by itself, with its sound still playing (app.js).
  await page.focus().catch(() => {})
  page.postMessage({go: path})
}

// The browser changed its address by itself. The server knows only the old one.
self.addEventListener("pushsubscriptionchange", event => {
  const {oldSubscription: old, newSubscription: fresh} = event
  if (!old) return
  event.waitUntil((async () => {
    const subscription = fresh ?? (await self.registration.pushManager.subscribe(old.options))
    await fetch("/push/renew", {
      method: "POST",
      headers: {"content-type": "application/json"},
      body: JSON.stringify({old: old.endpoint, subscription}),
    })
  })())
})
