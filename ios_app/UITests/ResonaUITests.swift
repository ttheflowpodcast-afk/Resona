import XCTest

final class ResonaUITests: XCTestCase {
  @MainActor
  func testArabicLaunchAndComputePreference() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_SA"]
    func openSettings() -> XCUIElement {
      app.launch()
      let create = app.buttons["create-project"]
      XCTAssertTrue(create.waitForExistence(timeout: 20))
      XCTAssertEqual(create.label, "مشروع جديد")
      app.buttons["model-settings"].tap()
      let toggle = app.switches["allow-gpu"]
      XCTAssertTrue(toggle.waitForExistence(timeout: 8))
      return toggle
    }
    func change(_ toggle: XCUIElement, to expected: String) {
      // A SwiftUI Form can expose the row and the inner UISwitch separately.
      let inner = toggle.switches.firstMatch
      let control = inner.exists ? inner : toggle
      XCTAssertTrue(control.isHittable)
      control.tap()
      let expectedValue = NSPredicate(format: "value == %@", expected)
      let observation = XCTNSPredicateExpectation(predicate: expectedValue, object: toggle)
      XCTAssertEqual(XCTWaiter().wait(for: [observation], timeout: 8), .completed)
      XCTAssertEqual(toggle.value as? String, expected)
    }
    let initial = openSettings()
    XCTAssertEqual(initial.value as? String, "0")
    change(initial, to: "1")
    app.terminate()
    let restored = openSettings()
    XCTAssertEqual(restored.value as? String, "1")
    change(restored, to: "0")
    app.terminate()
  }
}
