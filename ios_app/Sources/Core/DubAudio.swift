import Foundation
import ResonaDSP

struct FramePlan {
  var owners = [Float](repeating: 0, count: 384 * 192)
  var positions = [Float](repeating: 0, count: 384 * 3)
  var vowels = [Int32](repeating: 0, count: 384)
  let count: Int

  init(phones: ArabicPhones, hidden: [Float], scores: [Float], slot: Int) throws {
    guard scores.count == 128, hidden.count == 64 * 192, scores.allSatisfy(\.isFinite),
      hidden.allSatisfy(\.isFinite), slot >= 640
    else { throw ResonaError.invalidCue }
    let audible = phones.ids.indices.map { phones.ids[$0] >= 12 || scores[2 * $0 + 1] > 0 }
    func lengths(_ rate: Float) -> [Int] {
      phones.ids.indices.map { i in
        if !audible[i] { return 0 }
        let prediction = expm1(min(max(0, scores[2 * i]), log1p(400 as Float)))
        return max(1, Int((prediction / rate).rounded(.toNearestOrEven)))
      }
    }
    var lengthsByToken = lengths(1)
    let natural = lengthsByToken.reduce(0, +)
    guard natural > 1 else { throw ResonaError.noSpeech }
    let speed = min(1.15, max(1, Float(natural * 256) / Float(slot)))
    if speed > 1 { lengthsByToken = lengths(speed) }
    count = lengthsByToken.reduce(0, +)
    guard (2...384).contains(count), count * 256 * 4 <= slot * 5 else { throw ResonaError.tooLong }
    var frame = 0
    for (i, n) in lengthsByToken.enumerated() {
      for offset in 0..<n {
        owners.replaceSubrange(
          frame * 192..<(frame + 1) * 192, with: hidden[i * 192..<(i + 1) * 192])
        let relative = (Float(offset) + 0.5) / Float(n)
        positions[3 * frame] = relative
        positions[3 * frame + 1] = 1 - relative
        positions[3 * frame + 2] = log1p(Float(n)) / 4
        vowels[frame] = phones.ids[i] >= 41 ? 1 : 0
        frame += 1
      }
    }
  }
}

enum DubAudio {
  static func slot(_ cue: Cue) throws -> Int {
    guard cue.start >= 0, cue.end > cue.start, cue.end < 3_600_000_000_000 else {
      throw ResonaError.invalidTime
    }
    return Int(cue.end - cue.start) * 24
  }
  // Repeatable Gaussian excitation, independent of user or app state.
  static func excitation(count: Int, seed: UInt64) -> [Float] {
    var state = seed
    func uniform() -> Double {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return (Double(state >> 32) + 0.5) / 4_294_967_296
    }
    var values = [Float]()
    values.reserveCapacity(count)
    while values.count < count {
      let r = sqrt(-2 * log(uniform()))
      let theta = 2 * Double.pi * uniform()
      values.append(Float(r * cos(theta)))
      if values.count < count { values.append(Float(r * sin(theta))) }
    }
    return values
  }
  static func render(pitch: [Float], harmonic: [Float], noise: [Float], excitation: [Float]) throws
    -> [Float]
  {
    guard (2...384).contains(pitch.count) else { throw ResonaError.incompatible }
    let n = pitch.count * 256
    var output = [Float](repeating: 0, count: n)
    try Task.checkCancellation()
    guard
      resona_synthesize(
        pitch, pitch.count, harmonic, harmonic.count, noise, noise.count, excitation,
        excitation.count, &output, n) == 0
    else { throw ResonaError.incompatible }
    return output
  }
  static func fit(_ input: [Float], slot: Int) throws -> [Float] {
    guard slot >= 640, input.count >= 640, input.count <= 384 * 256, input.allSatisfy(\.isFinite)
    else { throw ResonaError.invalidTime }
    let peak = input.reduce(Float.zero) { max($0, abs($1)) }
    guard peak > 0.00001 else { throw ResonaError.noSpeech }
    let normalized = peak > 0.96 ? input.map { $0 * (0.96 / peak) } : input
    if input.count <= slot { return normalized }
    guard slot * 5 >= input.count * 4 else { throw ResonaError.tooLong }
    var output = [Float](repeating: 0, count: slot)
    let code = resona_wsola(
      normalized, normalized.count, &output, slot, { _ in Task.isCancelled ? 1 : 0 }, nil)
    if code == -2 { throw CancellationError() }
    guard code == 0 else { throw ResonaError.incompatible }
    return output
  }
}

// All positions are on the 24 kHz sample timeline. A block may span several overlapping lines.
struct DialogueMixer {
  struct Line {
    let start: Int64
    let samples: [Float]
  }
  var envelope: Float = 0
  mutating func mix(start: Int64, background: [Float], lines: [Line]) throws -> [Float] {
    guard (0...86_400_000_000_000).contains(start), background.count <= 240000,
      background.allSatisfy(\.isFinite)
    else { throw ResonaError.invalidTime }
    var dialog = [Float](repeating: 0, count: background.count)
    for line in lines {
      guard line.start >= 0, line.start < 86_400_000_000_000, line.samples.count <= 384 * 256 else {
        throw ResonaError.invalidTime
      }
      let offset = Int(line.start - start)
      let a = max(0, offset)
      let b = min(dialog.count, offset + line.samples.count)
      guard a < b else { continue }
      for i in a..<b {
        let k = i - offset
        let fade = min(1, Float(min(k, line.samples.count - 1 - k)) / 120)
        dialog[i] += line.samples[k] * fade
      }
    }
    for i in dialog.indices {
      let speech = dialog[i]
      guard speech.isFinite else { throw ResonaError.incompatible }
      let desired = min(1, abs(speech) * 10)
      envelope += (desired - envelope) * (desired > envelope ? 0.025 : 0.00045)
      let v = speech + background[i] * (1 - envelope * 0.42)
      let a = abs(v)
      dialog[i] = a <= 0.85 ? v : (v < 0 ? -1 : 1) * (0.85 + 0.14 * tanh((a - 0.85) / 0.14))
    }
    return dialog
  }
}
