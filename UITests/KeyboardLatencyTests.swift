import XCTest

final class KeyboardLatencyTests: XCTestCase {
    func testKeyboardLatencyWhileStreaming() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-kbprobe"]
        app.launch()
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        sleep(1)
        field.tap()
        field.typeText("Explain Bernoulli's equation with a derivation, a worked pipe-flow example and a labelled diagram.")
        app.buttons["Send"].tap()
        sleep(5)
        for _ in 0..<4 {
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            sleep(2)
        }
        print("INAPP_LATENCY", app.descendants(matching: .any).matching(identifier: "kbprobe").firstMatch.label)
        if app.buttons["Stop"].exists { app.buttons["Stop"].tap() }
    }
}

final class NavigationTests: XCTestCase {
    @MainActor
    func testFollowStreamingReply() {
        let app = XCUIApplication()
        app.launchArguments = ["-studyFixture", "-streamFixture"]
        app.launch()
        let lastLine = app.staticTexts["Double the resistance and the current halves."]
        XCTAssertTrue(lastLine.waitForExistence(timeout: 15))
        XCTAssertTrue(app.sliders["Resistance"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Regenerate"].waitForExistence(timeout: 6))
        XCTAssertTrue(lastLine.isHittable)
        XCTAssertFalse(app.buttons["Jump to latest reply"].exists)
    }

    @MainActor
    func testEndOfConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["-studyFixture"]
        app.launch()
        let jump = app.buttons["Jump to latest reply"]
        let composer = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(jump.exists)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.77)))
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Double the resistance'")).firstMatch.isHittable)
        app.buttons["open-effort"].tap()
        XCTAssertTrue(app.staticTexts["Model & effort"].waitForExistence(timeout: 4))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Model & effort"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(jump.exists)
    }
}
