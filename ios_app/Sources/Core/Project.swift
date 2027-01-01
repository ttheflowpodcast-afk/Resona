import Foundation

enum Port: String, Codable, Sendable {
  case video, audio, speech, turns, captions, timed, assigned, samples, srt, movie
}
enum Action: String, Codable, CaseIterable, Sendable {
  case video, audio, srt, separate, vad, diarize, recognize, align, translate, fit, assign,
    synthesize, stretch, mix, captions, mux
  var inputs: [Port] {
    switch self {
    case .video, .srt: []
    case .audio: [.video]
    case .separate, .vad: [.audio]
    case .diarize, .recognize: [.speech]
    case .align: [.captions, .turns]
    case .translate, .fit, .captions: [.captions]
    case .assign: [.timed, .turns]
    case .synthesize: [.assigned]
    case .stretch: [.samples, .timed]
    case .mix: [.samples, .audio]
    case .mux: [.video, .audio]
    }
  }
  var outputs: [Port] {
    switch self {
    case .video: [.video]
    case .audio, .mix: [.audio]
    case .separate: [.audio, .audio]
    case .vad: [.speech]
    case .diarize: [.turns]
    case .recognize, .align, .translate, .srt: [.captions]
    case .fit: [.timed]
    case .assign: [.assigned]
    case .synthesize, .stretch: [.samples]
    case .captions: [.srt]
    case .mux: [.movie]
    }
  }
}
struct Link: Codable, Equatable, Sendable {
  var source: UUID
  var outlet: Int = 0
}
struct Node: Identifiable, Codable, Equatable, Sendable {
  var id = UUID()
  var action: Action
  var inputs: [Link]
  var x: Double
  var y: Double
}
struct WorkflowGraph: Codable, Equatable, Sendable {
  enum Template: String, Codable, Sendable { case translateSRT, subtitle, dub }
  var version = 1
  var nodes = [Node]()
  var zoom = 1.0
  var panX = 0.0
  var panY = 0.0

  init(_ template: Template, translate: Bool = true) {
    func add(_ action: Action, _ links: Link...) -> Link {
      let n = Node(
        action: action, inputs: links, x: Double(nodes.count % 2) * 176 + 12,
        y: Double(nodes.count) * 92 + 20)
      nodes.append(n)
      return Link(source: n.id)
    }
    if template == .translateSRT {
      let srt = add(.srt)
      let lines = translate ? add(.translate, srt) : srt
      _ = add(.captions, lines)
      return
    }
    let video = add(.video)
    let audio = add(.audio, video)
    let voice = template == .dub ? add(.separate, audio) : audio
    let speech = add(.vad, voice)
    let recognized = add(.recognize, speech)
    if template == .subtitle {
      let lines = translate ? add(.translate, recognized) : recognized
      _ = add(.captions, lines)
      return
    }
    let turns = add(.diarize, speech)
    let aligned = add(.align, recognized, turns)
    let text = translate ? add(.translate, aligned) : aligned
    let timed = add(.fit, text)
    let assignment = add(.assign, timed, turns)
    let generated = add(.synthesize, assignment)
    let samples = add(.stretch, generated, timed)
    let final = add(.mix, samples, Link(source: voice.source, outlet: 1))
    _ = add(.mux, video, final)
    _ = add(.captions, text)
  }

  func plan(target: UUID? = nil) throws -> [Node] {
    guard version == 1, !nodes.isEmpty, nodes.count <= 256,
      Set(nodes.map(\.id)).count == nodes.count
    else { throw ResonaError.invalidGraph }
    let index = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    var active = Set<UUID>()
    var finished = Set<UUID>()
    var ordered = [Node]()
    func visit(_ id: UUID) throws {
      if finished.contains(id) { return }
      guard active.insert(id).inserted, let node = index[id],
        node.inputs.count == node.action.inputs.count
      else { throw ResonaError.invalidGraph }
      for (link, port) in zip(node.inputs, node.action.inputs) {
        guard let parent = index[link.source], parent.action.outputs.indices.contains(link.outlet),
          parent.action.outputs[link.outlet] == port
        else { throw ResonaError.invalidGraph }
        try visit(parent.id)
      }
      active.remove(id)
      finished.insert(id)
      ordered.append(node)
    }
    for node in nodes { try visit(node.id) }
    if let target {
      finished.removeAll()
      ordered.removeAll()
      try visit(target)
    }
    return ordered
  }
}
struct Edit: Codable, Sendable {
  var before: Cue
  var after: Cue
}
struct ProjectDocument: Codable, Identifiable, Sendable {
  var id = UUID()
  var version = 1
  var name: String
  var graph: WorkflowGraph
  var cues: [Cue]
  var revision = 0
  var mediaBookmark: Data?
  var speakers: [Speaker]?
  var movieName: String?
  var language: Int32 = 50259
  var playheadMS: Int64 = 0
  var selected: UUID?
  var history = [Edit]()
  var future = [Edit]()
  mutating func edit(_ cue: Cue) {
    guard let i = cues.firstIndex(where: { $0.id == cue.id }), cues[i] != cue else { return }
    var next = cue
    invalidateDub()
    if next.speaker != cues[i].speaker {
      for index in (speakers ?? []).indices where speakers?[index].reference == cue.id {
        try? speakers?[index].choose(.pending)
      }
    }
    if next.text != cues[i].text { next.translation = nil }
    if next.rendered != cues[i].rendered { next.pronunciation = nil }
    revision += 1
    next.revision = revision
    history.append(Edit(before: cues[i], after: next))
    if history.count > 100 { history.removeFirst() }
    future.removeAll()
    cues[i] = next
  }
  mutating func undo(redo: Bool = false) {
    guard let edit = redo ? future.popLast() : history.popLast(),
      let i = cues.firstIndex(where: { $0.id == edit.before.id })
    else { return }
    revision += 1
    invalidateDub()
    cues[i] = redo ? edit.after : edit.before
    cues[i].revision = revision
    if redo { history.append(edit) } else { future.append(edit) }
  }
  func save(in folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let data = try JSONEncoder().encode(self)
    try data.write(to: folder.appendingPathComponent(id.uuidString + ".json"), options: .atomic)
  }
}
