// Goes to another page the way a link does: LiveView swaps the page, and what is
// playing carries on.
export function visit(path) {
  const link = document.createElement("a")
  link.href = path
  link.dataset.phxLink = "redirect"
  link.dataset.phxLinkState = "push"
  link.hidden = true
  document.body.append(link)
  link.click()
  link.remove()
}
