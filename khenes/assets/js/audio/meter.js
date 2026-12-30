// How loud a Web Audio node is right now, from 0 (silence) to 1 (clipping),
// on a scale that looks the way it sounds.
import {linearToDb, rms} from "./voice_processing.mjs"

const FLOOR_DB = -55

export function meter(context, node) {
  const analyser = new AnalyserNode(context, {fftSize: 1024})
  node.connect(analyser)
  const frame = new Float32Array(analyser.fftSize)
  return () => {
    analyser.getFloatTimeDomainData(frame)
    return Math.min(1, Math.max(0, 1 - linearToDb(rms(frame)) / FLOOR_DB))
  }
}
