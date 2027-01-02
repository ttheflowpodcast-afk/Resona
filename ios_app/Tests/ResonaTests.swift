import CoreML
import ResonaDSP
import XCTest

@testable import Resona

final class ResonaTests: XCTestCase {
  func testBridge() {
    var out = [Float](repeating: 0, count: 3)
    let a: [Float] = [0, 0, 0]
    let b: [Float] = [1, 1, 1]
    XCTAssertEqual(resona_overlap(a, b, &out, 3), 0)
    XCTAssertEqual(out, [0, 0.5, 1])
  }
  func testCaption() throws {
    let cue = Cue(start: 1, end: 1200, text: "مرحبًا")
    XCTAssertEqual(try SRT.decode(SRT.encode([cue])).first?.text, cue.text)
  }
  func testPlans() throws {
    XCTAssertEqual(
      try WorkflowGraph(.translateSRT).plan().map(\.action), [.srt, .translate, .captions])
    XCTAssertFalse(
      try WorkflowGraph(.subtitle, translate: false).plan().contains { $0.action == .translate })
  }

  func testDecoderScores() throws {
    let scores = try MLMultiArray.floats([.nan, 4, 6, 9], [1, 4])
    XCTAssertEqual(try SequenceDecoder.bestToken(in: scores) { $0 != 3 }, 2)
    XCTAssertThrowsError(try SequenceDecoder.bestToken(in: scores) { _ in false })
    let doubles = try MLMultiArray(shape: [1, 3], dataType: .double)
    doubles[0] = 2
    doubles[1] = 9
    doubles[2] = 3
    XCTAssertEqual(try SequenceDecoder.bestToken(in: doubles) { _ in true }, 1)
  }

  func testBundledInventory() throws {
    let registry = try ModelRegistry.bundled()
    XCTAssertEqual(registry.packs.count, 7)
    XCTAssertEqual(Set(registry.packs.flatMap(\.components)).count, 12)
  }

  func testDependencySelection() throws {
    let caption = Cue(start: 0, end: 2000, text: "A train")
    var doc = ProjectDocument(name: "Test", graph: WorkflowGraph(.translateSRT), cues: [caption])
    XCTAssertEqual(try doc.requiredRoles(), ["mt"])
    doc.cues[0].translation = "قطار"
    XCTAssertTrue(try doc.requiredRoles().isEmpty)
  }

  func testBundledResourceRejectsTruncation() throws {
    let cache = ModelDownloadAndSingleCacheManager()
    let resources = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = resources.appendingPathComponent("EmbeddedModels")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: resources) }
    let pack = try XCTUnwrap(ModelRegistry.bundled().packs.first)
    XCTAssertNil(cache.bundledSource(pack, resources: resources))
    try Data([1, 2, 3]).write(to: folder.appendingPathComponent(pack.name))
    XCTAssertNil(cache.bundledSource(pack, resources: resources))
  }

  @MainActor
  func testOfflineBundledTranslationAndReuse() async throws {
    let cache = ModelDownloadAndSingleCacheManager()
    let registry = try ModelRegistry.bundled()
    let included = registry.packs.filter { cache.bundledSource($0) != nil }
    if included.isEmpty { throw XCTSkip("Build did not include development packs") }
    XCTAssertTrue(
      Set(["mt", "asr", "vad", "tts", "voice", "speaker"]).isSubset(of: Set(included.map(\.role))))
    let mt = try XCTUnwrap(included.first(where: { $0.role == "mt" }))
    let document = ProjectDocument(
      name: "Local subtitles", graph: WorkflowGraph(.translateSRT),
      cues: [Cue(start: 4125, end: 6000, text: "The train is late.")])
    let existing = cache.installed(mt)
    let first = try await StagedFullRAMOrchestrator.shared.run(
      document, job: UUID(), target: nil, gpu: false,
      preparing: { role in
        XCTAssertEqual(role, "mt")
        XCTAssertFalse(existing)
      }, progress: { _, _ in })
    XCTAssertTrue(cache.installed(mt))
    XCTAssertEqual(first.cues.first?.translation, "القطار متأخر")
    let branch = try XCTUnwrap(document.graph.nodes.first(where: { $0.action == .translate })?.id)
    let second = try await StagedFullRAMOrchestrator.shared.run(
      document, job: UUID(), target: branch, gpu: false,
      preparing: { _ in XCTFail("Warm run attempted to prepare a model again") },
      progress: { _, _ in })
    XCTAssertEqual(try SRT.encode(first.cues), try SRT.encode(second.cues))
  }
}
