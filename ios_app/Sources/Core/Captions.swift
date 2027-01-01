import Foundation

enum ResonaError: Error, Equatable {
  case invalidTime, invalidCue, invalidEncoding, tooLong, invalidGraph, missingModel
  case lowMemory, unauthorized, invalidPack, incompatible, noSpeech
}

struct Cue: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var start: Int64
  var end: Int64
  var text: String
  var translation: String?
  var pronunciation: String?
  var speaker: UUID?
  var uncertain: Bool?
  var revision = 0
  var rendered: String { translation ?? text }
}

enum SRT {
  static func milliseconds(_ raw: String) throws -> Int64 {
    let pieces = raw.trimmingCharacters(in: .whitespaces)
      .split(omittingEmptySubsequences: false) { ":,.".contains($0) }
    guard pieces.count == 4, pieces[0].count >= 2, pieces[0].count <= 6,
      pieces[1].count == 2, pieces[2].count == 2, pieces[3].count == 3,
      pieces.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
      let h = Int64(pieces[0]), let m = Int64(pieces[1]), m < 60,
      let s = Int64(pieces[2]), s < 60, let ms = Int64(pieces[3])
    else { throw ResonaError.invalidTime }
    return ((h * 60 + m) * 60 + s) * 1000 + ms
  }

  static func stamp(_ ms: Int64) -> String {
    String(
      format: "%02lld:%02lld:%02lld,%03lld", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60,
      ms % 1000)
  }

  static func decode(_ data: Data) throws -> [Cue] {
    guard data.count <= 16_777_216, var string = String(data: data, encoding: .utf8) else {
      throw ResonaError.invalidEncoding
    }
    if string.first == "\u{feff}" { string.removeFirst() }
    var result = [Cue]()
    var lines = [String]()
    func flush() throws {
      guard !lines.isEmpty else { return }
      if Int(lines[0]) != nil { lines.removeFirst() }
      guard lines.count >= 2 else { throw ResonaError.invalidCue }
      let times = lines[0].components(separatedBy: "-->")
      guard times.count == 2 else { throw ResonaError.invalidTime }
      let start = try milliseconds(times[0])
      let end = try milliseconds(times[1])
      guard end > start else { throw ResonaError.invalidTime }
      result.append(Cue(start: start, end: end, text: lines.dropFirst().joined(separator: "\n")))
      lines.removeAll(keepingCapacity: true)
    }
    for line in string.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
      if line.allSatisfy({ $0.isWhitespace }) { try flush() } else { lines.append(String(line)) }
    }
    try flush()
    guard !result.isEmpty else { throw ResonaError.invalidCue }
    return result
  }

  static func encode(_ cues: [Cue]) throws -> Data {
    guard !cues.isEmpty else { throw ResonaError.invalidCue }
    var output = Data()
    for (i, c) in cues.enumerated() {
      guard c.start >= 0, c.end > c.start, c.end < 3_600_000_000_000,
        !c.rendered.contains("\r"),
        !c.rendered.split(separator: "\n", omittingEmptySubsequences: false).contains(where: {
          $0.allSatisfy(\.isWhitespace)
        })
      else { throw ResonaError.invalidCue }
      output.append(
        contentsOf: "\(i+1)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(c.rendered)\n\n".utf8)
    }
    return output
  }
}

enum MemoryGate {
  static func admits(footprint: UInt64, available: UInt64, persistent: UInt64, transient: UInt64)
    -> Bool
  {
    let limit: UInt64 = 5_960_000_000
    let reserve = max(1_400_000_000, transient)
    guard footprint > 0, footprint <= limit, persistent > 0 else { return false }
    let room = min(limit - footprint, available)
    return persistent <= room && reserve <= room - persistent
  }
}
