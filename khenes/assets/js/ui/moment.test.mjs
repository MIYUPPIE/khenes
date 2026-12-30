import test from "node:test"
import assert from "node:assert/strict"
import {daysUntil, local, say} from "./moment.mjs"

const at = (day, hour, minute = 0, month = 0, year = 2027) => new Date(year, month, day, hour, minute)
const now = at(3, 20) // a Sunday evening
const full = (moment, from = now) => say("full", moment, from, "en-US").replaceAll("\u202f", " ")

test("the day in words while it is near, the date when it is not", () => {
  assert.equal(full(at(3, 21)), "Today, 9:00 PM")
  assert.equal(full(at(4, 9)), "Tomorrow, 9:00 AM")
  assert.equal(full(at(2, 9)), "Yesterday, 9:00 AM")
  assert.equal(full(at(7, 18, 30)), "Thursday, 6:30 PM")
  assert.equal(full(at(9, 9)), "Saturday, 9:00 AM")
  assert.match(full(at(10, 9)), /^Sun, Jan 10, 9:00 AM$/, "not \"Sunday\", which would be read as today")
  assert.match(full(at(10, 9, 0, 5, 2028)), /2028/)
})

test("tomorrow is after midnight, not after 24 hours", () => {
  assert.equal(daysUntil(at(4, 0, 5), at(3, 23, 55)), 1)
  assert.equal(daysUntil(at(3, 23, 55), at(3, 0, 5)), 0)
})

test("how long until, closer and closer", () => {
  const until = seconds => say("until", new Date(+now + seconds * 1000), now)
  assert.equal(until(3 * 86_400), "in 3 days")
  assert.equal(until(26 * 3600), "in 26 h")
  assert.equal(until(9 * 3600 + 600), "in 9 h")
  assert.equal(until(2 * 3600 + 20 * 60), "in 2 h 20 min")
  assert.equal(until(3600), "in 1 h")
  assert.equal(until(3599), "in 59:59")
  assert.equal(until(65), "in 1:05")
  assert.equal(until(0), "any moment now")
  assert.equal(until(-599), "any moment now")
  assert.equal(until(-600), "running late")
})

test("a leaf from the calendar", () => {
  assert.equal(say("day", at(3, 9), now, "en-US"), "3")
  assert.equal(say("month", at(3, 9), now, "en-US"), "Jan")
})

test("what a date field takes", () => assert.equal(local(at(3, 9, 5)), "2027-01-03T09:05"))
