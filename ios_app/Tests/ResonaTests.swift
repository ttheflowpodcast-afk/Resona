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
}
