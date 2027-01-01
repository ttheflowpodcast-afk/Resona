import Foundation

// Fixed vocabulary and MSA rules adapted from the pinned TinyVoca Arabic frontend.
// User-entered vowel marks are pronunciation hints, never replacements for caption text.
struct ArabicPhones: Equatable {
  let ids: [Int32]
  let stress: [Int32]
  private struct Letter {
    var symbol: String
    var marks = Set<UInt32>()
  }
  private static let consonants: [String: Int32] = [
    "ب": 12, "د": 13, "ج": 14, "ض": 15, "ف": 16, "ه": 17, "ي": 18, "ك": 19, "ل": 20, "م": 22,
    "ن": 23, "ق": 24,
    "ر": 25, "س": 26, "ص": 27, "ت": 28, "ة": 28, "ط": 29, "و": 30, "خ": 31, "ز": 32, "ذ": 33,
    "ظ": 34, "ح": 35,
    "غ": 36, "ش": 37, "ء": 38, "آ": 38, "أ": 38, "إ": 38, "ؤ": 38, "ئ": 38, "ع": 39, "ث": 40,
  ]
  private static let punctuation: [String: Int32] = [
    "،": 5, ",": 5, ".": 6, "؟": 7, "?": 7, "!": 8, "؛": 9, ";": 9, ":": 10, "…": 11,
  ]
  private static let irregular: [String: [Int32]] = [
    "هذا": [17, 44, 33, 44], "هذه": [17, 44, 33, 42, 17, 42], "ذلك": [33, 44, 20, 42, 19, 41],
    "تلك": [28, 42, 20, 19, 41], "لكن": [20, 44, 19, 42, 23], "الله": [38, 41, 20, 21, 44, 17],
    "مئة": [22, 42, 38, 41], "مائة": [22, 42, 38, 41],
  ]
  static func bare(_ input: String) -> String {
    String(
      String.UnicodeScalarView(
        input.precomposedStringWithCanonicalMapping.unicodeScalars.filter {
          !(0x64b...0x652).contains($0.value) && $0.value != 0x670 && $0.value != 0x640
        }))
  }
  static func checkedHint(_ cue: Cue) throws -> String {
    let hint = cue.pronunciation ?? cue.rendered
    guard bare(hint) == bare(cue.rendered) else { throw ResonaError.invalidCue }
    return hint
  }
  init(_ input: String) throws {
    guard input.utf8.count <= 4096 else { throw ResonaError.tooLong }
    var ids: [Int32] = [1]
    var stress: [Int32] = [0]
    var words = [[Letter]]()
    var letters = [Letter]()
    func word() {
      if !letters.isEmpty {
        words.append(letters)
        letters = []
      }
    }
    func phrase(_ punctuation: Int32?) throws {
      word()
      var strings = [[Int32]]()
      for (i, w) in words.enumerated() {
        var (symbols, joined) = try Self.wordPhones(w, first: i == 0, last: i == words.count - 1)
        if joined, i > 0, let prev = strings.last?.last {
          let short: [Int32: Int32] = [44: 41, 45: 42, 46: 43, 48: 47]
          if let value = short[prev] {
            strings[i - 1].removeLast()
            strings[i - 1].append(value)
          } else if prev < 41 {
            let prior = words[i - 1].map(\.symbol).joined()
            strings[i - 1].append(
              ["هم", "أنتم", "لكم", "عليهم", "بكم", "منهم"].contains(prior)
                ? 43 : (prior == "من" ? 41 : 42))
          }
        }
        for k in symbols.indices where symbols[k] == 41 || symbols[k] == 44 {
          let previous: Int32 = k > 0 ? symbols[k - 1] : 0
          let next: Int32 = k + 1 < symbols.count ? symbols[k + 1] : 0
          if [15, 21, 24, 25, 27, 29, 31, 34, 36].contains(previous)
            || [15, 21, 24, 27, 29, 34].contains(next)
          {
            symbols[k] = symbols[k] == 41 ? 47 : 48
          }
        }
        guard !symbols.isEmpty else { throw ResonaError.invalidCue }
        strings.append(symbols)
      }
      for (i, symbols) in strings.enumerated() {
        if i > 0 {
          ids.append(3)
          stress.append(0)
        }
        let accent = Self.accent(symbols)
        ids += symbols
        stress += symbols.indices.map { $0 == accent ? Int32(1) : Int32(0) }
      }
      if let p = punctuation, !strings.isEmpty {
        ids.append(p)
        stress.append(0)
      }
      words = []
    }
    for scalar in input.precomposedStringWithCanonicalMapping.unicodeScalars {
      let c = String(scalar)
      if scalar.properties.isWhitespace {
        word()
      } else if let p = Self.punctuation[c] {
        try phrase(p)
      } else if (0x64b...0x652).contains(scalar.value) || scalar.value == 0x670 {
        guard !letters.isEmpty else { throw ResonaError.invalidCue }
        letters[letters.count - 1].marks.insert(scalar.value)
      } else if scalar.value == 0x640 {
        continue
      } else if Self.consonants[c] != nil || ["ٱ", "ا", "ى"].contains(c) {
        letters.append(Letter(symbol: c))
      } else {
        throw ResonaError.incompatible
      }
    }
    try phrase(nil)
    guard ids.contains(where: { $0 >= 12 }) else { throw ResonaError.invalidCue }
    ids.append(2)
    stress.append(0)
    guard ids.count <= 64 else { throw ResonaError.tooLong }
    self.ids = ids
    self.stress = stress
  }
  private static func wordPhones(_ original: [Letter], first: Bool, last: Bool) throws -> (
    [Int32], Bool
  ) {
    var word = original
    let bare = word.map(\.symbol).joined()
    if var known = irregular[bare] {
      if !first && bare.hasPrefix("ال") { known.removeFirst(2) }
      return (known, bare.hasPrefix("ال"))
    }
    var i = 0
    var joined = false
    var out = [Int32]()
    if word.count > 3, ["و", "ف", "ب", "ك"].contains(word[0].symbol), word[1].symbol == "ا",
      word[2].symbol == "ل", let letter = consonants[word[0].symbol]
    {
      out += [letter, word[0].symbol == "ب" ? 42 : 41]
      i = 1
    }
    if i + 2 < word.count, ["ا", "ٱ"].contains(word[i].symbol), word[i + 1].symbol == "ل" {
      joined = i == 0
      if joined && first { out += [38, 41] }
      i += 2
      if "تثدذرزسشصضطظلن".contains(word[i].symbol) {
        word[i].marks.insert(0x651)
      } else {
        out.append(20)
      }
    } else if word[0].symbol == "ا" || word[0].symbol == "ٱ" {
      joined = true
      if first { out += [38, word[0].marks.contains(0x64e) ? 41 : 42] }
      i = 1
    }
    for j in i..<word.count {
      let c = word[j].symbol
      let m = word[j].marks
      let final = j == word.count - 1
      let vowels = m.filter { (0x64b...0x650).contains($0) }
      guard vowels.count <= 1 else { throw ResonaError.invalidCue }
      if c == "ا" || c == "ى" {
        if out.last == 41 {
          out[out.count - 1] = 44
        } else if c == "ى" && out.last == 42 {
          out[out.count - 1] = 45
        } else if j == 0
          || !(word[j - 1].marks.contains(0x64b) || (final && word[j - 1].symbol == "و"))
        {
          out.append(44)
        }
        continue
      }
      if c == "آ" {
        out += [38, 44]
        continue
      }
      if vowels.isEmpty && !m.contains(0x651)
        && ((c == "ي" && out.last == 42) || (c == "و" && out.last == 43))
      {
        out[out.count - 1] += 3
        continue
      }
      if c == "ة" && last { continue }
      guard let id = consonants[c] else { throw ResonaError.invalidCue }
      out.append(id)
      if m.contains(0x651) { out.append(id) }
      if m.contains(0x670) { out.append(44) }
      if let v = vowels.first {
        let vowel: Int32 = [41, 43, 42][Int((v - 0x64b) % 3)]
        if v <= 0x64d {
          if !last { out += [vowel, 23] } else if vowel == 41 && c != "ة" { out.append(44) }
        } else if !final || !last {
          out.append(vowel)
        }
      } else if ["أ", "إ"].contains(c), !m.contains(0x652), !final,
        !["ا", "و", "ي"].contains(word[j + 1].symbol)
      {
        out.append(c == "إ" ? 42 : 41)
      }
    }
    return (out, joined)
  }
  private static func accent(_ phones: [Int32]) -> Int? {
    let v = phones.indices.filter { phones[$0] >= 41 }
    guard v.count >= 2 else { return v.first }
    func weight(_ n: Int) -> Int {
      let coda = n + 1 < v.count ? max(0, v[n + 1] - v[n] - 2) : phones.count - 1 - v[n]
      return coda + ([44, 45, 46, 48].contains(phones[v[n]]) ? 2 : 1)
    }
    if weight(v.count - 1) >= 3 { return v.last }
    if v.count == 2 || weight(v.count - 2) >= 2 { return v[v.count - 2] }
    return v[v.count - 3]
  }
}
