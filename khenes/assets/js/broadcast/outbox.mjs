// The pieces of a recording on their way to the server: numbered, in order, and
// kept for a while after they are sent, because a connection that has died takes
// a few of them with it. No browser in here, so every rule is tested directly
// (outbox.test.mjs).
//
// A piece is a 32-bit number and the data (KhenesWeb.BroadcastChannel reads it).
const KEEP = 90 // pieces of one second; the server waits a minute at most

export function createOutbox(send) {
  let count = 0
  let open = false
  let kept = [] // [number, piece], oldest first
  let writing = Promise.resolve() // data arrives by promise and must stay in order

  function number(n, data) {
    const piece = new Uint8Array(data.byteLength + 4)
    new DataView(piece.buffer).setUint32(0, n)
    piece.set(new Uint8Array(data), 4)
    return piece.buffer
  }

  return {
    // `data` is an ArrayBuffer, or a promise of one.
    add(data) {
      const n = count++
      writing = writing.then(async () => {
        const piece = number(n, await data)
        kept.push([n, piece])
        if (kept.length > KEEP) kept.shift()
        if (open) send(piece)
      })
      return writing
    },
    // The line went down. Pieces pile up until it is back.
    hold() {
      open = false
    },
    // The line is up and the server wants piece `next` and everything after it.
    // False when that piece is long gone: the recording cannot be picked up.
    resume(next) {
      kept = kept.filter(([n]) => n >= next)
      if (kept.length && kept[0][0] > next) return false
      open = true
      for (const [, piece] of kept) send(piece)
      return true
    },
    // Resolves once everything added so far has been handed over.
    empty: () => writing,
  }
}
