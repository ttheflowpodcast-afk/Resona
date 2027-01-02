import CoreML
import Foundation
import ResonaDSP

enum PredictionError: Error {
  case inputSize, missingOutput(String), scoreShape, noFiniteScore, nonFiniteEncoding
}

extension MLMultiArray {
  static func floats(_ values: [Float], _ shape: [NSNumber]) throws -> MLMultiArray {
    let a = try MLMultiArray(shape: shape, dataType: .float32)
    guard a.count == values.count else { throw PredictionError.inputSize }
    values.withUnsafeBufferPointer { buf in
      if let base = buf.baseAddress {
        a.dataPointer.assumingMemoryBound(to: Float.self).update(from: base, count: buf.count)
      }
    }
    return a
  }
  static func integers(_ values: [Int32]) throws -> MLMultiArray {
    let a = try MLMultiArray(shape: [1, NSNumber(value: values.count)], dataType: .int32)
    for i in values.indices { a[i] = NSNumber(value: values[i]) }
    return a
  }
}
extension MLModel {
  func run(_ inputs: [String: MLMultiArray], output: String) throws -> MLMultiArray {
    try Task.checkCancellation()
    let provider = try MLDictionaryFeatureProvider(
      dictionary: inputs.mapValues { MLFeatureValue(multiArray: $0) })
    guard let value = try prediction(from: provider).featureValue(for: output)?.multiArrayValue
    else { throw PredictionError.missingOutput(output) }
    return value
  }
}

struct SequenceDecoder {
  let model: MLModel
  func next(_ tokens: [Int32], encoded: MLMultiArray, mask: MLMultiArray?, allowed: (Int32) -> Bool)
    throws -> Int32
  {
    guard !tokens.isEmpty && tokens.count <= 64 else { throw ResonaError.tooLong }
    let padded = tokens + Array(repeating: Int32(0), count: 64 - tokens.count)
    var selection = [Float](repeating: 0, count: 64)
    selection[tokens.count - 1] = 1
    var input = [
      "encoded": encoded, "ids": try MLMultiArray.integers(padded),
      "selector": try MLMultiArray.floats(selection, [1, 1, 64]),
    ]
    input["mask"] = mask
    let scores = try model.run(input, output: "logits")
    return try Self.bestToken(in: scores, allowed: allowed)
  }

  // Core ML can return a strided view. Padding is not part of the vocabulary.
  static func bestToken(in scores: MLMultiArray, allowed: (Int32) -> Bool) throws -> Int32 {
    guard scores.shape.count == 2, scores.shape[0].intValue == 1,
      scores.count > 0, scores.count <= Int(Int32.max),
      [.float16, .float32, .double].contains(scores.dataType)
    else { throw PredictionError.scoreShape }
    var best = -Float.infinity
    var token: Int32 = -1
    func consider(_ i: Int, _ score: Float) {
      if score.isFinite && score > best && allowed(Int32(i)) {
        best = score
        token = Int32(i)
      }
    }
    if scores.dataType == .float32 && scores.strides.last?.intValue == 1 {
      let floats = scores.dataPointer.assumingMemoryBound(to: Float.self)
      for i in 0..<scores.count { consider(i, floats[i]) }
    } else {
      for i in 0..<scores.count { consider(i, scores[[0, NSNumber(value: i)]].floatValue) }
    }
    guard token >= 0 else { throw PredictionError.noFiniteScore }
    return token
  }
}
struct Translator {
  let encoder: MLModel
  let decoder: SequenceDecoder
  let vocabulary: MarianVocabulary
  init(at folder: URL, gpu: Bool) throws {
    vocabulary = try JSONDecoder().decode(
      MarianVocabulary.self, from: Data(contentsOf: folder.appendingPathComponent("marian.json")))
    encoder = try ModelFactory.load("MarianEncoder", at: folder, gpu: gpu)
    decoder = SequenceDecoder(model: try ModelFactory.load("MarianDecoder", at: folder, gpu: gpu))
  }
  func translate(_ line: String) throws -> String {
    let source = try vocabulary.encode(line)
    let mask = try MLMultiArray.integers((0..<64).map { $0 < source.count ? 1 : 0 })
    let tokens = try MLMultiArray.integers(
      source + Array(repeating: 62801, count: 64 - source.count))
    let encoded = try encoder.run(["tokens": tokens, "mask": mask], output: "encoded")
    guard encoded[0].floatValue.isFinite else { throw PredictionError.nonFiniteEncoding }
    var output: [Int32] = [62801]
    while output.count <= 64 {
      let id = try autoreleasepool {
        try decoder.next(output, encoded: encoded, mask: mask) { $0 != 62801 }
      }
      if id == 0 {
        let text = try vocabulary.decode(Array(output.dropFirst()))
        guard !text.isEmpty else { throw ResonaError.invalidCue }
        return text
      }
      output.append(id)
    }
    throw ResonaError.tooLong
  }
}

struct SpeechDetector {
  let model: MLModel
  func containsSpeech(_ pcm: [Float]) throws -> Bool {
    var state = try MLMultiArray.floats(Array(repeating: 0, count: 256), [2, 1, 128])
    var active = 0
    for offset in stride(from: 0, to: pcm.count, by: 512) {
      try Task.checkCancellation()
      let hit = try autoreleasepool {
        var samples = [Float](repeating: 0, count: 576)
        for i in max(0, offset - 64)..<min(pcm.count, offset + 512) {
          samples[i - offset + 64] = pcm[i]
        }
        let input = try MLDictionaryFeatureProvider(dictionary: [
          "samples": MLFeatureValue(multiArray: try .floats(samples, [1, 576])),
          "previous": MLFeatureValue(multiArray: state),
        ])
        let out = try model.prediction(from: input)
        guard let next = out.featureValue(for: "nextState")?.multiArrayValue,
          let score = out.featureValue(for: "probability")?.multiArrayValue
        else { throw ResonaError.incompatible }
        state = next
        return score[0].floatValue
      }
      if hit > 0.5 { active += 1 } else if hit < 0.35 { active = 0 }
      if active >= 2 { return true }
    }
    return false
  }
}

struct Recognizer {
  struct Vocabulary: Decodable {
    let pieces: [Data]
    let filters: [[Float]]
  }
  let vocabulary: Vocabulary
  let filters: [Float]
  let encoder: MLModel
  let decoder: SequenceDecoder
  init(at folder: URL, gpu: Bool) throws {
    vocabulary = try JSONDecoder().decode(
      Vocabulary.self, from: Data(contentsOf: folder.appendingPathComponent("whisper.json")))
    filters = vocabulary.filters.flatMap { $0 }
    encoder = try ModelFactory.load("WhisperEncoder", at: folder, gpu: gpu)
    decoder = SequenceDecoder(model: try ModelFactory.load("WhisperDecoder", at: folder, gpu: gpu))
  }
  func recognize(_ pcm: [Float], start: Int64, language: Int32) throws -> [Cue] {
    var mel = [Float](repeating: 0, count: 240000)
    guard resona_mel(pcm, pcm.count, filters, filters.count, &mel, 240000) == 0 else {
      throw ResonaError.incompatible
    }
    let encoded = try encoder.run(["mel": try .floats(mel, [1, 80, 3000])], output: "encoded")
    var tokens: [Int32] = [50258, language, 50359]
    var data = Data()
    var result = [Cue]()
    var from: Int32 = 0
    let limit = Int32((pcm.count + 319) / 320)
    while tokens.count <= 64 {
      let token = try autoreleasepool {
        try decoder.next(tokens, encoded: encoded, mask: nil) { id in
          if tokens.count == 3 { return (50364...50364 + min(50, limit)).contains(id) }
          if id == 50257 { return data.isEmpty && !result.isEmpty }
          if id < 50257 { return tokens.last.map { $0 < 50364 } == true || data.isEmpty }
          if id < 50364 { return false }
          let step = id - 50364
          if data.isEmpty && (tokens.last ?? 0) >= 50364 && (tokens.dropLast().last ?? 0) >= 50364 {
            return false
          }
          return step <= limit && (data.isEmpty ? step >= from : step > from)
        }
      }
      if token == 50257 { return result }
      tokens.append(token)
      if token >= 50364 {
        let step = token - 50364
        if !data.isEmpty {
          let line = String(decoding: data, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
          if !line.isEmpty {
            result.append(
              Cue(
                start: start + 20 * Int64(from),
                end: start + min(Int64(pcm.count) / 16, 20 * Int64(step)), text: line))
          }
          data.removeAll()
        }
        from = step
        if step == limit { return result }
      } else {
        data.append(vocabulary.pieces[Int(token)])
      }
    }
    throw ResonaError.tooLong
  }
}
