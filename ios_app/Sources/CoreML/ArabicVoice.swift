import CoreML
import Foundation

extension MLMultiArray {
  static func scalarLength(_ count: Int) throws -> MLMultiArray {
    let a = try MLMultiArray(shape: [1], dataType: .int32)
    a[0] = NSNumber(value: count)
    return a
  }
  func flatten(_ expected: [Int]) throws -> [Float] {
    guard shape.map(\.intValue) == expected, dataType == .float32 else {
      throw ResonaError.incompatible
    }
    let sizes = strides.map(\.intValue)
    var width = 1
    for i in expected.indices.reversed() {
      if expected[i] > 1 && sizes[i] != width {
        return (0..<count).map { self[$0].floatValue }
      }
      width *= expected[i]
    }
    return Array(
      UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: Float.self), count: count))
  }
}
extension MLModel {
  func predictArrays(_ input: [String: MLMultiArray], _ outputs: [String: [Int]]) throws -> [String:
    [Float]]
  {
    try Task.checkCancellation()
    let provider = try MLDictionaryFeatureProvider(
      dictionary: input.mapValues { MLFeatureValue(multiArray: $0) })
    let response = try prediction(from: provider)
    var result = [String: [Float]]()
    for (key, dims) in outputs {
      guard let value = response.featureValue(for: key)?.multiArrayValue else {
        throw ResonaError.incompatible
      }
      result[key] = try value.flatten(dims)
    }
    return result
  }
}
struct ArabicVoice {
  let timing: MLModel
  let acoustic: MLModel
  init(at url: URL, gpu: Bool) throws {
    timing = try ModelFactory.load("ArabicTiming", at: url, gpu: gpu)
    acoustic = try ModelFactory.load("ArabicAcoustic", at: url, gpu: gpu)
  }
  func generate(_ cue: Cue) throws -> [Float] {
    let phones = try ArabicPhones(ArabicPhones.checkedHint(cue))
    let pad = [Int32](repeating: 0, count: 64 - phones.ids.count)
    let slot = try DubAudio.slot(cue)
    let first = try timing.predictArrays(
      [
        "phones": .integers(phones.ids + pad), "stress": .integers(phones.stress + pad),
        "length": .scalarLength(phones.ids.count),
      ], ["hidden": [1, 64, 192], "durationScores": [1, 64, 2]])
    guard let hidden = first["hidden"], let scores = first["durationScores"] else {
      throw ResonaError.incompatible
    }
    let plan = try FramePlan(phones: phones, hidden: hidden, scores: scores, slot: slot)
    let second = try acoustic.predictArrays(
      [
        "owners": .floats(plan.owners, [1, 384, 192]),
        "positions": .floats(plan.positions, [1, 384, 3]),
        "length": .scalarLength(plan.count), "vowels": .integers(plan.vowels),
      ],
      ["frequency": [1, 384], "harmonic": [1, 384, 98], "noise": [1, 384, 36]])
    guard let frequency = second["frequency"], let harmonic = second["harmonic"],
      let noise = second["noise"]
    else { throw ResonaError.incompatible }
    let wave = try DubAudio.render(
      pitch: Array(frequency.prefix(plan.count)), harmonic: Array(harmonic.prefix(plan.count * 98)),
      noise: Array(noise.prefix(plan.count * 36)),
      excitation: DubAudio.excitation(count: plan.count * 256, seed: 42))
    return try DubAudio.fit(wave, slot: slot)
  }
}
