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
    let initial = openSettings()
    XCTAssertEqual(initial.value as? String, "0")
    initial.tap()
    XCTAssertEqual(initial.value as? String, "1")
    app.terminate()
    let restored = openSettings()
    XCTAssertEqual(restored.value as? String, "1")
    restored.tap()
    XCTAssertEqual(restored.value as? String, "0")
    app.terminate()
  }
}
