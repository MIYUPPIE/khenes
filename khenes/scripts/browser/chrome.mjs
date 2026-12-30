// A small Chrome driver over the DevTools protocol: enough to click, type,
// wait and take pictures, with nothing to install (Node 22+ has WebSocket).
import {spawn} from "node:child_process"
import {mkdtempSync, rmSync, writeFileSync} from "node:fs"
import {tmpdir} from "node:os"
import {join} from "node:path"

export const sleep = ms => new Promise(r => setTimeout(r, ms))

// `background` leaves Chrome's rules for hidden pages on, to test under them.
export async function launch({flags = [], background = false} = {}) {
  const profile = mkdtempSync(join(tmpdir(), "khenes-chrome-"))
  const child = spawn(process.env.CHROME ?? "/usr/bin/google-chrome", [
    "--headless=new", "--remote-debugging-port=0", "--no-first-run", "--hide-scrollbars",
    ...(background ? [] : ["--mute-audio", "--disable-background-timer-throttling", "--disable-backgrounding-occluded-windows",
      "--disable-renderer-backgrounding", "--autoplay-policy=no-user-gesture-required"]),
    "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream",
    `--user-data-dir=${profile}`, ...flags, "about:blank",
  ])
  // A script that fails or is cut short must not leave its browser running.
  process.on("exit", () => child.kill())
  for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(1))
  const endpoint = await new Promise((resolve, reject) => {
    child.stderr.on("data", d => {
      const m = /DevTools listening on (ws:\/\/\S+)/.exec(d)
      if (m) resolve(m[1])
    })
    child.on("exit", code => reject(new Error(`chrome exited ${code}`)))
  })
  const ws = new WebSocket(endpoint)
  await new Promise(r => ws.addEventListener("open", r))

  let id = 0
  const pending = new Map()
  const sessions = new Map()
  ws.addEventListener("message", ({data}) => {
    const msg = JSON.parse(data)
    if (msg.id) {
      const {resolve, reject, method} = pending.get(msg.id)
      pending.delete(msg.id)
      return msg.error ? reject(new Error(`${method}: ${msg.error.message}`)) : resolve(msg.result)
    }
    sessions.get(msg.sessionId)?.(msg)
  })
  const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
    pending.set(++id, {resolve, reject, method})
    ws.send(JSON.stringify({id, method, params, sessionId}))
  })

  return {
    // Each person gets their own cookies and storage.
    async person() {
      const {browserContextId} = await send("Target.createBrowserContext")
      return {page: opts => openPage(send, sessions, browserContextId, opts)}
    },
    // The one the browser itself belongs to. Only this one can be sent push
    // messages: to Chrome the others are private windows.
    owner: {page: opts => openPage(send, sessions, undefined, opts)},
    async close() {
      ws.close()
      const gone = new Promise(r => child.on("exit", r))
      child.kill()
      await gone
      rmSync(profile, {recursive: true, force: true, maxRetries: 5})
    },
  }
}

async function openPage(send, sessions, browserContextId, {width = 1280, height = 800, scheme = "light", dense = 1} = {}) {
  const {targetId} = await send("Target.createTarget", {url: "about:blank", browserContextId, newWindow: true})
  const {sessionId} = await send("Target.attachToTarget", {targetId, flatten: true})
  const call = (method, params) => send(method, params, sessionId)
  const phone = width < 600
  const errors = []
  const mine = target => !browserContextId || target.browserContextId === browserContextId
  const page = {errors, dialogs: [], acceptDialogs: true, label: ""}

  const heard = {}
  sessions.set(sessionId, ({method, params}) => {
    heard[method]?.(params)
    const at = page.label ? `${page.label}: ` : ""
    if (method === "Runtime.exceptionThrown") errors.push(at + (params.exceptionDetails.exception?.description ?? params.exceptionDetails.text))
    if (method === "Runtime.consoleAPICalled" && params.type === "error") errors.push(at + params.args.map(a => a.value ?? a.description).join(" "))
    if (method === "Log.entryAdded" && params.entry.level === "error") errors.push(`${at}${params.entry.text} ${params.entry.url ?? ""}`)
    if (method === "Page.javascriptDialogOpening") {
      page.dialogs.push(params.message)
      call("Page.handleJavaScriptDialog", {accept: page.acceptDialogs}).catch(() => {})
    }
  })

  const size = h => call("Emulation.setDeviceMetricsOverride", {width, height: h, deviceScaleFactor: dense, mobile: phone})
  for (const domain of ["Page", "Runtime", "Log"]) await call(`${domain}.enable`)
  await size(height)
  await call("Emulation.setFocusEmulationEnabled", {enabled: true})
  if (phone) await call("Emulation.setTouchEmulationEnabled", {enabled: true})
  await call("Emulation.setEmulatedMedia", {features: [{name: "prefers-color-scheme", value: scheme}]})

  return Object.assign(page, {
    call,

    // Another tab in front of it: the page is hidden, as with a locked screen.
    async hide() {
      await call("Emulation.setFocusEmulationEnabled", {enabled: false})
      const {windowId} = await send("Browser.getWindowForTarget", {targetId})
      await send("Browser.setWindowBounds", {windowId, bounds: {windowState: "minimized"}})
      await page.until("document.hidden", "the page to be hidden", 5000)
    },
    async show() {
      const {windowId} = await send("Browser.getWindowForTarget", {targetId})
      await send("Browser.setWindowBounds", {windowId, bounds: {windowState: "normal"}})
      await call("Emulation.setFocusEmulationEnabled", {enabled: true})
      await page.until("!document.hidden", "the page to be seen again", 5000)
    },

    // The browser's own settings for this person.
    browser: (method, params) => send(method, {...params, browserContextId}),

    // Takes the connection away from the page and from its service worker.
    async network(on) {
      const conditions = {offline: !on, latency: 0, downloadThroughput: -1, uploadThroughput: -1}
      const {targetInfos} = await send("Target.getTargets")
      const workers = targetInfos.filter(t => t.type === "service_worker" && mine(t))
      await call("Network.enable")
      await call("Network.emulateNetworkConditions", conditions)
      for (const {targetId: id} of workers) {
        const {sessionId: at} = await send("Target.attachToTarget", {targetId: id, flatten: true})
        await send("Network.enable", {}, at)
        await send("Network.emulateNetworkConditions", conditions, at)
      }
    },

    // The service worker behind the page, to look into and to wait for.
    async worker() {
      const {targetInfos} = await send("Target.getTargets")
      const {targetId: id} = targetInfos.find(t => t.type === "service_worker" && mine(t))
      const {sessionId: at} = await send("Target.attachToTarget", {targetId: id, flatten: true})
      const run = async expression => {
        const {result, exceptionDetails} = await send("Runtime.evaluate", {expression, returnByValue: true, awaitPromise: true}, at)
        if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text)
        return result.value
      }
      return {
        eval: run,
        async until(expression, timeout = 5000) {
          const end = Date.now() + timeout
          for (;;) {
            const value = await run(expression)
            if (value) return value
            if (Date.now() > end) throw new Error(`service worker: timed out waiting for ${expression}`)
            await sleep(50)
          }
        },
      }
    },

    // What the browser does when its push service has a message.
    async push(origin, data) {
      const registration = new Promise(resolve => {
        heard["ServiceWorker.workerRegistrationUpdated"] = ({registrations}) => {
          const mine = registrations.find(r => !r.isDeleted && r.scopeURL.startsWith(origin))
          if (mine) resolve(mine.registrationId)
        }
      })
      await call("ServiceWorker.enable")
      await call("ServiceWorker.deliverPushMessage", {origin, registrationId: await registration, data})
    },

    async eval(expression) {
      const {result, exceptionDetails} = await call("Runtime.evaluate", {expression, returnByValue: true, awaitPromise: true, userGesture: true})
      if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text)
      return result.value
    },

    // Polls until the expression is truthy, and says what it was waiting for.
    async until(expression, what = expression, timeout = 20000) {
      const end = Date.now() + timeout
      for (;;) {
        const value = await page.eval(expression).catch(() => null)
        if (value) return value
        if (Date.now() > end) throw new Error(`${page.label || "page"}: timed out waiting for ${what}`)
        await sleep(40)
      }
    },

    // Resolves once the page is loaded and its LiveView, if any, has joined.
    async goto(url) {
      await page.eval("document.__leaving = true").catch(() => {})
      await call("Page.navigate", {url})
      await page.ready()
    },
    ready: () => page.until(`!document.__leaving && document.readyState === "complete" &&
      (!document.querySelector("[data-phx-main]") || !!document.querySelector("[data-phx-main].phx-connected"))`, "the page to connect"),

    async box(selector) {
      await page.until(`!!document.querySelector(${JSON.stringify(selector)})`, selector)
      return page.eval(`(() => {
        const el = document.querySelector(${JSON.stringify(selector)})
        el.scrollIntoView({block: "center", behavior: "instant"})
        const r = el.getBoundingClientRect()
        const x = r.x + r.width / 2, y = r.y + r.height / 2
        const top = document.elementFromPoint(x, y)
        return {x, y, w: r.width, h: r.height, covered: !(el === top || el.contains(top) || top?.contains(el))}
      })()`)
    },

    // A real pointer click, so an element hidden under another one fails here.
    async click(selector, {count = 1} = {}) {
      const {x, y, covered} = await page.box(selector)
      if (covered) throw new Error(`${selector} is covered by another element`)
      for (let n = 1; n <= count; n++)
        for (const type of ["mousePressed", "mouseReleased"])
          await call("Input.dispatchMouseEvent", {type, x, y, button: "left", clickCount: n})
    },

    async type(selector, text) {
      await page.until(`!!document.querySelector(${JSON.stringify(selector)})`, selector)
      await page.eval(`document.querySelector(${JSON.stringify(selector)}).focus()`)
      await call("Input.insertText", {text})
    },

    // What choosing files in the browser's own window does.
    async choose(selector, files) {
      await page.until(`!!document.querySelector(${JSON.stringify(selector)})`, selector)
      const {root} = await call("DOM.getDocument")
      const {nodeId} = await call("DOM.querySelector", {nodeId: root.nodeId, selector})
      await call("DOM.setFileInputFiles", {nodeId, files})
    },

    async press(key, modifiers = 0) {
      const code = key.length === 1 ? key.toUpperCase().charCodeAt(0) : {Enter: 13, Escape: 27, " ": 32, ArrowRight: 39, ArrowLeft: 37}[key]
      const text = key === "Enter" ? "\r" : key.length === 1 && !modifiers ? key : undefined
      await call("Input.dispatchKeyEvent", {type: "keyDown", key, text, modifiers, windowsVirtualKeyCode: code})
      await call("Input.dispatchKeyEvent", {type: "keyUp", key, modifiers, windowsVirtualKeyCode: code})
    },

    text: selector => page.eval(`document.querySelector(${JSON.stringify(selector)})?.innerText`),

    // Whole page in one picture: grow the window to the content first.
    async picture(file, {full = true} = {}) {
      if (full) {
        const tall = await page.eval("document.documentElement.scrollHeight")
        if (tall > height) await size(Math.min(tall, 2600)).then(() => sleep(120))
      }
      const {data} = await call("Page.captureScreenshot", {format: "png"})
      writeFileSync(file, Buffer.from(data, "base64"))
      if (full) await size(height)
    },

    overflow: () => page.eval("document.documentElement.scrollWidth - document.documentElement.clientWidth"),
    close: () => send("Target.closeTarget", {targetId}),
  })
}

export async function signIn(page, base, email, password = "demo-password-123") {
  await page.goto(`${base}/users/log-in`)
  await page.eval(`(() => {
    const form = document.querySelector("#login_form_password")
    form.querySelector('[name="user[email]"]').value = ${JSON.stringify(email)}
    form.querySelector('[name="user[password]"]').value = ${JSON.stringify(password)}
    document.__leaving = true
    form.requestSubmit()
  })()`)
  await page.ready()
}
