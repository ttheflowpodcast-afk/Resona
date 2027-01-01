import Foundation

extension WorkflowGraph {
  // Node IDs and canvas positions may differ. Both inbound port order and outlet
  // number matter: swapping the speech and background outlets is not equivalent.
  func hasSameWiring(as other: WorkflowGraph) -> Bool {
    guard nodes.count == other.nodes.count, (try? plan()) != nil, (try? other.plan()) != nil,
      Set(nodes.map(\.action)).count == nodes.count,
      Set(other.nodes.map(\.action)).count == other.nodes.count
    else { return false }
    let source = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.action) })
    let original = Dictionary(uniqueKeysWithValues: other.nodes.map { ($0.id, $0.action) })
    return nodes.allSatisfy { node in
      guard let prior = other.nodes.first(where: { $0.action == node.action }) else { return false }
      return zip(node.inputs, prior.inputs).allSatisfy {
        $0.outlet == $1.outlet && source[$0.source] == original[$1.source]
      }
    }
  }
  var template: Template? {
    let candidate: Template =
      nodes.contains { $0.action == .srt }
      ? .translateSRT : (nodes.contains { $0.action == .mux } ? .dub : .subtitle)
    let translating = nodes.contains { $0.action == .translate }
    return hasSameWiring(as: WorkflowGraph(candidate, translate: translating)) ? candidate : nil
  }
}

extension ProjectDocument {
  func requiredRoles(for target: UUID? = nil) throws -> Set<String> {
    guard graph.template != nil else { throw ResonaError.invalidGraph }
    let actions = Set(try graph.plan(target: target).map(\.action))
    var roles = Set<String>()
    if actions.contains(.translate) {
      guard language == 50259 else { throw ResonaError.incompatible }
      if cues.isEmpty || cues.contains(where: { $0.translation == nil }) { roles.insert("mt") }
    }
    if actions.contains(.recognize) && cues.isEmpty { roles.formUnion(["vad", "asr"]) }
    if actions.contains(.separate) { roles.insert("separation") }
    if actions.contains(.diarize) && speakers == nil { roles.insert("speaker") }
    if actions.contains(.mux), speakers != nil {
      let map = try verifiedSpeakers()
      let active = Set(cues.compactMap(\.speaker)).compactMap { map[$0]?.choice }
      guard active.contains(where: { $0 != .excluded }) else { throw ResonaError.noSpeech }
      roles.insert("tts")
      if active.contains(.authorized) { roles.insert("voice") }
    }
    return roles
  }

  mutating func importLayout(_ data: Data) throws {
    let imported = try Interchange.read(data)
    guard imported.hasSameWiring(as: graph), imported.template != nil else {
      throw ResonaError.invalidGraph
    }
    // Keep existing IDs and bindings. A workflow cannot replace media, edits,
    // runtime settings, voice permissions or speakers.
    let positions = Dictionary(
      uniqueKeysWithValues: imported.nodes.map { ($0.action, ($0.x, $0.y)) })
    for i in graph.nodes.indices {
      if let position = positions[graph.nodes[i].action] {
        graph.nodes[i].x = position.0
        graph.nodes[i].y = position.1
      }
    }
    revision += 1
  }
}
