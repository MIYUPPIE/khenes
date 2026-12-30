// The server's public key as the browser wants it, and whether two are the same.
export function bytes(base64url) {
  const text = atob(base64url.replaceAll("-", "+").replaceAll("_", "/"))
  return Uint8Array.from(text, letter => letter.charCodeAt(0))
}

export function sameKey(a, b) {
  if (!a || !b) return false
  const [one, two] = [new Uint8Array(a), new Uint8Array(b)]
  return one.length === two.length && one.every((byte, i) => byte === two[i])
}
