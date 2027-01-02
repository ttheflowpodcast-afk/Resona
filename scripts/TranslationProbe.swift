import Foundation

#if canImport(CoreML)
  import CoreML
#endif

// Use the application's parser, project, graph, tokenizer and translation implementation.
// The Linux check exercises only the contract with the Python reference.
@main
struct TranslationProbe {
  struct Line: Decodable {
    var sourceIDs: [Int32]
    var targetIDs: [Int32]
    var text: String
  }
  struct Results: Encodable {
    var cues = 0
    var encoded = 0
    var decoded = 0
    var firstTokens = 0
    var matchingTranslations = 0
    var matchingTimes = 0
    var coldComputations = 0
    var warmComputations = 0
    var restoredEdits = false
    var matchingExports = false
    var native = false
  }
  static let fm = FileManager.default
  static func file(_ name: String) -> URL { URL(fileURLWithPath: name) }
  static func main() throws {
    let lines = try JSONDecoder().decode(
      [Line].self, from: Data(contentsOf: file("reference.json")))
    let input = try SRT.decode(Data(contentsOf: file("input.srt")))
    guard input.count == lines.count, input.count == 3 else { throw ResonaError.invalidCue }
    let project = ProjectDocument(name: "SRT", graph: WorkflowGraph(.translateSRT), cues: input)
    guard let branch = project.graph.nodes.first(where: { $0.action == .translate })?.id,
      try project.graph.plan().map(\.action) == [.srt, .translate, .captions],
      try project.graph.plan(target: branch).map(\.action) == [.srt, .translate],
      try project.requiredRoles() == ["mt"],
      try project.requiredRoles(for: branch) == ["mt"]
    else { throw ResonaError.invalidGraph }
    var report = Results(cues: input.count)
    let folder = file("model")
    let vocab = try JSONDecoder().decode(
      MarianVocabulary.self,
      from: Data(contentsOf: folder.appendingPathComponent("marian.json")))
    for i in lines.indices {
      if try vocab.encode(input[i].text) == lines[i].sourceIDs { report.encoded += 1 }
      if try vocab.decode(lines[i].targetIDs) == lines[i].text { report.decoded += 1 }
    }
    var result = project
    #if canImport(CoreML)
      if !CommandLine.arguments.contains("--portable") {
        report.native = true
        for name in ["MarianEncoder", "MarianDecoder"] {
          let temp = try MLModel.compileModel(at: file(".private/converted/\(name).mlpackage"))
          try fm.moveItem(at: temp, to: folder.appendingPathComponent(name + ".mlmodelc"))
        }
        let model = try Translator(at: folder, gpu: false)
        let cache = URL.applicationSupportDirectory.appendingPathComponent(
          "Intermediates/" + project.id.uuidString, isDirectory: true)
        guard !fm.fileExists(atPath: cache.path) else { throw ResonaError.incompatible }
        defer { try? fm.removeItem(at: cache) }
        // Exercise the first step with actual encoder outputs, independently of the complete decode.
        for i in lines.indices {
          let source = try model.vocabulary.encode(input[i].text)
          let mask = try MLMultiArray.integers((0..<64).map { $0 < source.count ? 1 : 0 })
          let ids = try MLMultiArray.integers(
            source + Array(repeating: 62801, count: 64 - source.count))
          let hidden = try model.encoder.run(["tokens": ids, "mask": mask], output: "encoded")
          let first = try model.decoder.next([62801], encoded: hidden, mask: mask) { $0 != 62801 }
          if first == lines[i].targetIDs.first { report.firstTokens += 1 }
        }
        var previous = Data()
        for warm in [false, true] {
          var current = project
          let store = try ArtifactStore(project: project.id, gpu: false)
          var calls = 0
          for node in try current.graph.plan(target: warm ? branch : nil)
          where node.action == .translate {
            for i in current.cues.indices {
              let cue = current.cues[i]
              let translated: String = try store.memo(
                node.action, model: folder, language: project.language,
                offset: cue.start, input: Data(cue.text.utf8)
              ) {
                calls += 1
                return try autoreleasepool { try model.translate(cue.text) }
              }
              current.cues[i].translation = translated
            }
          }
          let exported = try SRT.encode(current.cues)
          if warm {
            report.warmComputations = calls
            report.matchingExports = previous == exported
          } else {
            report.coldComputations = calls
            previous = exported
            result = current
          }
        }
        let export = try SRT.encode(result.cues)
        try export.write(to: file("swift.srt"))
        let parsed = try SRT.decode(export)
        guard parsed.count == input.count else { throw ResonaError.invalidCue }
        for i in parsed.indices {
          if parsed[i].start == input[i].start && parsed[i].end == input[i].end {
            report.matchingTimes += 1
          }
          if parsed[i].text == lines[i].text { report.matchingTranslations += 1 }
        }
        guard try result.requiredRoles().isEmpty else { throw ResonaError.invalidGraph }
      }
    #endif
    result.selected = result.cues[1].id
    result.playheadMS = result.cues[1].start
    var edited = result.cues[1]
    edited.translation = "تعديل"
    result.edit(edited)
    try result.save(in: file("projects"))
    let path = file("projects/" + result.id.uuidString + ".json")
    var restored = try JSONDecoder().decode(ProjectDocument.self, from: Data(contentsOf: path))
    restored.undo()
    let unchanged = restored.cues[1].rendered == result.history.last?.before.rendered
    restored.undo(redo: true)
    report.restoredEdits =
      unchanged && restored.cues[1].rendered == edited.translation
      && restored.id == result.id && restored.selected == result.selected
      && restored.playheadMS == result.playheadMS
    try JSONEncoder().encode(report).write(to: file("metrics.json"))
  }
}
