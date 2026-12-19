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

        // Put away the moment a message is sent. It still goes, and what was said meanwhile is here on the way back.
        box.tap(); box.typeText("Back in a minute")
        app.buttons["Send"].tap()
        putAway()
        // Robin answers once the phone has stopped listening.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = springboard.staticTexts["never there"].waitForExistence(timeout: 12)
        app.activate()
        hears("Back in a minute")
        hears("Said while you were away")
        appears(app.descendants(matching: .any)["New messages"].firstMatch, "the line above what is new")
        keep("back")

        // Closed and opened again, with words not sent yet.
        box.tap(); box.typeText("Half a thought")
        putAway()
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

    /// Apple's own check that everything has a name, a kind and room for a finger, on made-up chats.
    /// Colors are tested with the palette, and large text with pictures. Apple's versions of those also stop at words passing under a bar.
    func testEveryoneCanUseIt() throws {
        var found: [String] = []
        for scene in ["welcome", "join", "list", "chat", "info", "new", "left", "settings"] {
            app.launchEnvironment["HILLTOP_SCENE"] = scene
            app.launch()
            _ = app.staticTexts["never there"].waitForExistence(timeout: 1.5)
            // The keyboard is Apple's, and covers part of ours.
            if app.keyboards.firstMatch.exists {
                let top = app.keyboards.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.3))
                top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "\(scene): the keyboard goes away")
            }
            try app.performAccessibilityAudit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) { issue in
                // “Seen by” is only read, never tapped.
                if issue.element?.label.hasPrefix("Seen by") == true { return true }
                found.append("\(scene): \(issue.compactDescription) \(issue.element?.debugDescription.split(separator: "\n").first { $0.contains("label") || $0.contains("identifier") } ?? "")")
                return true
            }
        }
        // On its side, the words still have room above the keyboard.
        app.launchEnvironment["HILLTOP_SCENE"] = "draft"
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let box = app.textViews["message"]
        appears(box, "the chat"); box.tap()
        XCTAssertTrue(app.buttons["Send"].isHittable)
        keep("landscape", of: XCUIScreen.main.screenshot())
        XCTAssertEqual(found, [])
    }

    private func putAway() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
    }
    private func say(_ words: String, in box: XCUIElement) { box.tap(); box.typeText(words); app.buttons["Send"].tap(); hears(words) }
    private func tap(_ it: XCUIElement) { appears(it, it.description); it.tap() }
    private func appears(_ it: XCUIElement, _ what: String) { XCTAssertTrue(it.waitForExistence(timeout: 15), "\(what) never came") }
    /// A message is one element that reads who, what and when.
    private func hears(_ words: String) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20), "“\(words)” never came")
    }
    private func keep(_ name: String, of shot: XCUIScreenshot? = nil) {
        let picture = XCTAttachment(screenshot: shot ?? app.screenshot()); picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }
}
