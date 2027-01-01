import Foundation

enum VoiceChoice: String, Codable, Sendable {
  case pending, generic, authorized, excluded
}
struct Speaker: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  var label: String
  var choice: VoiceChoice = .pending
  var reference: UUID?
  var permissionRevision = 0
  mutating func choose(_ option: VoiceChoice, reference: UUID? = nil) throws {
    if option == .authorized && reference == nil { throw ResonaError.unauthorized }
    permissionRevision += 1
    choice = option
    self.reference = option == .authorized ? reference : nil
  }
}
struct SpeakerTracker {
  struct Match {
    let id: UUID
    let uncertain: Bool
  }
  private var centers = [(id: UUID, unit: [Float], count: Int)]()
  private func normalized(_ values: [Float]) throws -> [Float] {
    let norm = sqrt(values.reduce(Float.zero) { $0 + $1 * $1 })
    guard values.count == 192, norm.isFinite, norm > 0.0001 else { throw ResonaError.invalidCue }
    return values.map { $0 / norm }
  }
  mutating func identify(_ values: [Float]) throws -> Match {
    let vector = try normalized(values)
    let ranked = centers.indices.map { i in
      (i, zip(centers[i].unit, vector).reduce(Float.zero) { $0 + $1.0 * $1.1 })
    }.sorted { $0.1 > $1.1 }
    if let (i, score) = ranked.first, score >= 0.53 {
      let uncertain = score < 0.66 || (ranked.count > 1 && score - ranked[1].1 < 0.09)
      if !uncertain {
        let prior = centers[i]
        centers[i].unit = try normalized(
          zip(prior.unit, vector).map { $0 * Float(min(prior.count, 8)) + $1 })
        centers[i].count += 1
      }
      return Match(id: centers[i].id, uncertain: uncertain)
    }
    guard centers.count < 64 else { throw ResonaError.tooLong }
    let id = UUID()
    centers.append((id, vector, 1))
    return Match(id: id, uncertain: (ranked.first?.1 ?? 0) > 0.4)
  }
}
extension ProjectDocument {
  var isDub: Bool { graph.nodes.contains { $0.action == .mux } }
  func cleanReference(_ cue: Cue) -> Bool {
    guard cue.speaker != nil, cue.uncertain != true, cue.end - cue.start >= 3100 else {
      return false
    }
    let start = cue.start + (cue.end - cue.start - 3000) / 2
    return !cues.contains { $0.id != cue.id && $0.start < start + 3000 && $0.end > start }
  }
  func verifiedSpeakers() throws -> [UUID: Speaker] {
    guard !cues.isEmpty, let speakers, !speakers.isEmpty,
      Set(speakers.map(\.id)).count == speakers.count
    else { throw ResonaError.unauthorized }
    let map = Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0) })
    for id in Set(cues.compactMap(\.speaker)) {
      guard let speaker = map[id], speaker.choice != .pending else {
        throw ResonaError.unauthorized
      }
      if speaker.choice == .authorized {
        guard let ref = cues.first(where: { $0.id == speaker.reference }), ref.speaker == id,
          cleanReference(ref)
        else { throw ResonaError.unauthorized }
      }
    }
    guard cues.allSatisfy({ $0.speaker != nil && $0.uncertain != true }) else {
      throw ResonaError.unauthorized
    }
    return map
  }
  mutating func updateVoice(id: UUID, choice: VoiceChoice, reference: UUID? = nil) throws {
    guard let i = speakers?.firstIndex(where: { $0.id == id }) else {
      throw ResonaError.unauthorized
    }
    if choice == .authorized {
      guard let cue = cues.first(where: { $0.id == reference }), cue.speaker == id,
        cleanReference(cue)
      else { throw ResonaError.unauthorized }
    }
    try speakers?[i].choose(choice, reference: reference)
    revision += 1
    invalidateDub()
  }
  mutating func invalidateDub() {
    // Keep prior exports on disk. Only unlink the current revision.
    movieName = nil
  }
  static var exports: URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Exports", isDirectory: true)
  }
  var movie: URL? {
    guard let name = movieName, name.hasSuffix(".mov"),
      UUID(uuidString: String(name.dropLast(4))) != nil
    else { return nil }
    return Self.exports.appendingPathComponent(name)
  }
}
extension ProjectDocument {
  var outputCues: [Cue] {
    guard movie != nil, let speakers else { return cues }
    let excluded = Set(speakers.filter { $0.choice == .excluded }.map(\.id))
    return cues.filter { cue in cue.speaker.map { !excluded.contains($0) } ?? true }
  }
}
