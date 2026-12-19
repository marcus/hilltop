import XCTest

/// The real app against a real server, with Robin answering from the command line. `scripts/live-check.sh` runs it.
@MainActor final class JourneyTests: XCTestCase {
    private lazy var app = XCUIApplication()

    func testJoinTalkLeaveAndComeBack() throws {
        continueAfterFailure = false
        let given = ProcessInfo.processInfo.environment
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()

        // The first chat needs only a name.
        let name = app.textFields["Your name"]
        appears(name, "the welcome")
        XCTAssertFalse(app.buttons["Start Chat"].isEnabled)
        name.tap(); name.typeText("Sam")
        app.buttons["Start Chat"].tap()
        appears(app.staticTexts["It’s just you here"], "a new chat")

        // A friend's link, typed into the app.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["New Chat"])
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"]
        appears(field, "a place for the link")
        field.tap(); field.typeText(link)
        appears(app.staticTexts["Robin invited you to Tiny Kart"], "the invitation")
        keep("join")
        app.buttons["Join"].tap()

        // Talking, and hearing back.
        let box = app.textViews["message"]
        appears(box, "the chat")
        say("Hello from my phone", in: box)
        hears("Hi Sam, good to see you")
        box.tap(); box.typeText("@Ro")
        tap(app.buttons["Mention Robin"])
        box.typeText("is the corner fixed?")
        app.buttons["Send"].tap()
        hears("Yes, it is fixed")
        XCTAssertEqual(box.value as? String, "", "the box empties when its words are sent")
        keep("chat")

        // Out of sight, then back. What was said meanwhile is here, and so are the words not sent yet.
        say("Back in a minute", in: box)
        box.tap(); box.typeText("Half a thought")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        // Robin answers once the phone has stopped listening.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = springboard.staticTexts["never there"].waitForExistence(timeout: 12)
        app.activate()
        hears("Said while you were away")
        XCTAssertEqual(box.value as? String, "Half a thought")
        keep("back")

        // Closed and opened again.
        app.terminate()
        app.launchEnvironment["HILLTOP_USE_SERVER"] = nil
        app.launch()
        appears(box, "the same chat after opening again")
        XCTAssertEqual(box.value as? String, "Half a thought")
        hears("Said while you were away")

        // Inviting someone ends in the share sheet.
        app.buttons["Invite or Bring an Agent"].tap()
        tap(app.buttons["Share Link"])
        appears(app.otherElements["ActivityListView"], "the share sheet")
        keep("share")
        app.terminate(); app.launch()

        // Leaving ends the chat here.
        appears(box, "the chat")
        app.navigationBars.buttons["Chat Info"].firstMatch.tap()
        keep("info")
        tap(app.buttons["Leave Chat"].firstMatch)
        let sure = app.buttons.matching(identifier: "Leave Chat").allElementsBoundByIndex.last(where: \.isHittable)
        sure?.tap()
        appears(app.buttons["Delete Chat"], "the end of the chat")
        keep("left")
    }

    private func say(_ words: String, in box: XCUIElement) { box.tap(); box.typeText(words); app.buttons["Send"].tap(); hears(words) }
    private func tap(_ it: XCUIElement) { appears(it, it.description); it.tap() }
    private func appears(_ it: XCUIElement, _ what: String) { XCTAssertTrue(it.waitForExistence(timeout: 15), "\(what) never came") }
    /// A message is one element that reads who, what and when.
    private func hears(_ words: String) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20), "“\(words)” never came")
    }
    private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot()); picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }
}
