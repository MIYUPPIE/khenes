// What to tell someone checking their microphone. Levels run from 0 (silence,
// -55 dB) to 1 (clipping); see meter.js.
//
// Talking has gaps, so the loudest moment of the last few seconds is what
// counts, not the average.
export function advice(loudest) {
  if (loudest < 0.12) return {level: "silent", text: "We can't hear you yet. Say a few words, or pick another microphone."}
  if (loudest < 0.4) return {level: "quiet", text: "A little quiet. Move closer or speak up."}
  if (loudest > 0.93) return {level: "loud", text: "Too loud. Move back a little."}
  return {level: "good", text: "You sound good."}
}

// Remembers the loudest level of the last `span` milliseconds.
export function peakHold(span = 3000) {
  let levels = []
  return (level, now) => {
    levels = levels.filter(([, at]) => now - at < span)
    levels.push([level, now])
    return Math.max(...levels.map(([each]) => each))
  }
}
