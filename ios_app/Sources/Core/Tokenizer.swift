import Foundation

struct MarianVocabulary: Decodable, Sendable {
  private let tokens: [String]
  private let scores: [String: Float]
  private let ids: [String: Int32]
  private let width: Int
  private let unknownScore: Float
  enum VocabularyError: Error { case invalidVocabulary, unknownToken, invalidToken }
  enum Keys: String, CodingKey { case tokens, scores }
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    tokens = try container.decode([String].self, forKey: .tokens)
    scores = try container.decode([String: Float].self, forKey: .scores)
    guard tokens.count == 62802, tokens[4] == ">>ara<<", tokens[0] == "</s>",
      Set(tokens).count == tokens.count, let low = scores.values.min()
    else { throw VocabularyError.invalidVocabulary }
    ids = Dictionary(
      uniqueKeysWithValues: tokens.enumerated().map { ($0.element, Int32($0.offset)) })
    width = scores.keys.map(\.count).max() ?? 1
    unknownScore = low - 10
  }

  // Unigram Viterbi search. Only the reviewed English -> Arabic direction.
  func encode(_ line: String) throws -> [Int32] {
    guard line.utf8.count <= 4096 else { throw ResonaError.tooLong }
    let words = line.precomposedStringWithCompatibilityMapping.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { throw ResonaError.invalidCue }
    let chars = Array("▁" + words.joined(separator: "▁"))
    var best = Array(repeating: -Float.infinity, count: chars.count + 1)
    var prev = Array(repeating: (0, Int32(1)), count: chars.count + 1)
    best[0] = 0
    for i in chars.indices {
      var part = ""
      for j in i..<min(i + width, chars.count) {
        part.append(chars[j])
        guard let score = scores[part] ?? (j == i ? unknownScore : nil) else { continue }
        if best[i] + score > best[j + 1] {
          best[j + 1] = best[i] + score
          prev[j + 1] = (i, ids[part] ?? 1)
        }
      }
    }
    var end = chars.count
    var reverse = [Int32]()
    while end > 0 {
      let (before, token) = prev[end]
      reverse.append(token)
      end = before
    }
    guard reverse.count <= 62 else { throw ResonaError.tooLong }
    return [4] + reverse.reversed() + [0]
  }
  func decode(_ output: [Int32]) throws -> String {
    var result = ""
    for id in output {
      if id == 0 { break }
      if id == 1 { throw VocabularyError.unknownToken }
      guard id > 1, id < 62801 else { throw VocabularyError.invalidToken }
      if id != 4 { result += tokens[Int(id)] }
    }
    return result.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespaces)
  }
}
