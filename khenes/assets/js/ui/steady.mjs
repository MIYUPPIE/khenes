// When LiveView cannot get back in, it starts the page over. For someone who is
// reading that is right. For someone listening with a locked phone and a weak
// signal it is the end: the sound stops, and a phone does not let a new page start
// it again by itself. So while something plays, or the host is on the air, the page
// stays and only the connection is tried again, which Phoenix does anyway (1, 2, 5
// and then every 10 seconds). Once it is quiet, the next failure starts it over.
export function steady(liveSocket, busy) {
  const startOver = liveSocket.reloadWithJitter
  if (!startOver) return false
  liveSocket.reloadWithJitter = function (...args) {
    if (!busy()) return startOver.apply(this, args)
  }
  return true
}
