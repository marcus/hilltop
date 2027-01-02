import XCTest

/// The real app against a real server, with Robin answering from the command line. `scripts/live-check.sh` runs it.
@MainActor final class JourneyTests: XCTestCase {
    private lazy var app = XCUIApplication()

    func testFindDrafts() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "waiting-thread"
        app.launch()
        let reply = app.textViews["reply"], message = app.textViews["message"]
        appears(reply, "the thread")
        appears(element("Remove corner.png"), "the waiting picture")
        back()
        tap(message)
        message.typeText("Try the shorter course")
        backToList()
        tap(app.searchFields.firstMatch)
        tap(app.buttons["Drafts"])
        let picture = element("4 files")
        appears(picture, "the picture-only draft")
        keep("drafts")
        tap(picture)
        appears(reply, "the original thread")
        appears(element("Remove corner.png"), "the picture is still there")
        tap(reply)
        reply.typeText("The last bend")
        back()
        XCTAssertEqual(message.stringValue, "Try the shorter course")
        backToList()
        tap(app.searchFields.firstMatch)
        tap(app.buttons["Drafts"])
        tap(element("The last bend"))
        appears(reply, "the edited reply")
        XCTAssertEqual(reply.stringValue, "The last bend")
        keep("resumed")
        tap(app.buttons["Send"])
        appears(element("The last bend"), "the sent reply")
        back()
        backToList()
        tap(app.searchFields.firstMatch)
        tap(app.buttons["Drafts"])
        XCTAssertFalse(element("The last bend").exists)
        tap(element("Try the shorter course"))
        appears(message, "the chat")
        XCTAssertEqual(message.stringValue, "Try the shorter course")
    }

    func testSayHello() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "hello"
        app.launch()
        let hello = app.buttons["Say Hello to Wren"], box = app.textViews["message"]
        appears(hello, "Wren’s arrival")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
        tap(hello)
        appears(app.keyboards.firstMatch, "the keyboard")
        let greeting = "Hi @Wren! Can you reply in a thread so I know you can hear me?"
        XCTAssertEqual(box.stringValue, greeting)
        XCTAssertFalse(hello.exists)
        box.typeText(" Thanks!")
        XCTAssertEqual(box.stringValue, greeting + " Thanks!")
        keep("hello-editable")
        tap(app.buttons["Send"])
        appears(element("Thanks!"), "the greeting")
        XCTAssertEqual(box.stringValue, "")
    }

    func testMemberProfile() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "groups-general"
        app.launch()
        let line = element("Second one it is")
        appears(line, "Sam’s message")
        line.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: 18)).tap()
        tap(app.buttons["Set Status"])
        let field = app.textFields["Status"]
        tap(field)
        field.typeText("Drawing tracks\n")
        appears(app.staticTexts["Drawing tracks"], "the saved status")
        keep("my-profile")
        tap(app.buttons["Close Profile"])
        XCTAssertFalse(app.navigationBars["Thread"].exists)
        app.launchEnvironment["HILLTOP_SCENE"] = "groups-page"
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Robin'")).firstMatch)
        appears(app.buttons["Message Robin"], "a way to write to Robin")
        keep("profile")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
        tap(app.buttons["Message Robin"])
        appears(app.navigationBars["Robin"], "the direct chat")
    }

    func testChoosingANotificationSound() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "settings"
        app.launch()
        tap(app.buttons["Sound, System Default"])
        tap(app.buttons["Glass"])
        tap(app.buttons["Close Settings"])
        tap(app.buttons["Settings"])
        // Playing it again is a button of its own, on a row that opens a menu.
        let play = app.buttons["Play Glass"], below = app.staticTexts["Set notifications for each chat in Chat Info."], place = below.frame
        tap(play); XCTAssertFalse(app.buttons["Bell"].waitForExistence(timeout: 2), "Play opened the menu")
        XCTAssertGreaterThanOrEqual(min(play.frame.width, play.frame.height), 44)
        tap(app.buttons["Sound, Glass"])
        tap(app.buttons["None"])
        appears(app.buttons["Sound, None"], "notifications without sound")
        XCTAssertFalse(app.buttons["Play None"].exists, "there is nothing to play")
        XCTAssertEqual(below.frame, place, "the row stays as tall as it was")
    }

    /// Chosen in the system's picker, moved into the circle, and one touch away from a drawn icon again.
    func testAPictureInPlaceOfYourIcon() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "settings"
        app.launch()
        let icon = app.buttons["Change Your Icon"], choose = app.buttons["Choose Picture"]
        tap(icon); appears(choose, "the way to a picture"); keep("icon-choices")
        choose.tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        appears(photo, "the photos"); photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let use = app.buttons["Use Picture"], zoom = app.sliders["Zoom"]
        appears(use, "the crop"); XCTAssertTrue(use.wait(for: \.isEnabled, toEqual: true, timeout: 10), "the picture never came")
        zoom.adjust(toNormalizedSliderPosition: 0.3)
        let picture = app.images["Picture"], middle = picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 40, dy: 60))); keep("icon-crop")
        use.tap()
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "Picture", timeout: 10), "it is \(icon.value ?? "")"); keep("icon-picture")
        tap(icon); tap(app.buttons["coral songbird"])
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "coral songbird", timeout: 10), "it is \(icon.value ?? "")")
    }

    /// Letters on another color, then a picture described in words. Apple's own sheet has a stand-in here.
    func testAGroupsIcon() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "groups-page"; app.launchEnvironment["HILLTOP_PLAYGROUND"] = "pretend"
        app.launch()
        let icon = app.buttons["Change Group Icon"], create = app.buttons["Create a Picture"], words = app.textFields["What should it show?"], use = app.buttons["Use Picture"], done = app.buttons["Done Making"]
        let checks: XCUIAccessibilityAuditType = [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
        appears(icon, "the group"); keep("group-letters")
        tap(icon); appears(app.buttons["Pink"], "the colors"); keep("group-choices"); try app.performAccessibilityAudit(for: checks)
        app.buttons["Pink"].tap()
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "Pink", timeout: 10), "it is \(icon.value ?? "")"); keep("group-color")
        tap(icon); tap(create); appears(words, "what to write"); XCTAssertFalse(app.buttons["Create"].isEnabled); keep("maker-start")
        // Return means Create.
        words.typeText("a red kite over a hill\n"); appears(app.staticTexts["a red kite over a hill"], "Apple's sheet with the words"); tap(done)
        XCTAssertTrue(use.wait(for: \.isEnabled, toEqual: true, timeout: 10), "the picture never came"); keep("maker-one")
        tap(app.buttons["Create Another"]); tap(done)
        let first = app.buttons["Picture 1 of 2"]
        tap(first); XCTAssertTrue(first.isSelected); keep("maker-several"); try app.performAccessibilityAudit(for: checks)
        use.tap()
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "Picture", timeout: 10), "it is \(icon.value ?? "")"); keep("group-picture")

        // And one for yourself.
        app.launchEnvironment["HILLTOP_SCENE"] = "settings"; app.launch()
        let yours = app.buttons["Change Your Icon"]
        tap(yours); appears(create, "the way to make one"); keep("your-choices"); create.tap()
        appears(words, "what to write"); words.typeText("a paper boat"); tap(app.buttons["Create"]); tap(done)
        XCTAssertTrue(use.wait(for: \.isEnabled, toEqual: true, timeout: 10), "the picture never came"); use.tap()
        XCTAssertTrue(yours.wait(for: \.stringValue, toEqual: "Picture", timeout: 10), "it is \(yours.value ?? "")"); keep("your-picture")
        // Without Apple Intelligence nothing speaks of it.
        app.launchEnvironment["HILLTOP_PLAYGROUND"] = nil; app.launch()
        tap(yours); appears(app.buttons["Choose Picture"], "the other ways"); XCTAssertFalse(create.exists); keep("your-choices-plain")
    }

    /// Your name can take more than one line there, and Return still means done. A device goes by a swipe or from its menu, and either asks first.
    func testYourNameAndDevicesInSettings() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "settings-devices-in"
        app.launch()
        let name = app.textFields["Your Name"]
        tap(name); appears(app.keyboards.firstMatch, "the keyboard"); name.typeText("my\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Return puts the keyboard away")
        XCTAssertTrue((name.value as? String)?.contains("\n") == false && (name.value as? String)?.contains("my") == true, "the name is \(name.value ?? "")")

        let device = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Workshop desktop'")).firstMatch, asks = app.navigationBars["Remove Workshop desktop?"]
        for _ in 0..<4 where !device.isHittable { app.swipeUp(velocity: .slow) }
        device.swipeLeft(); tap(app.buttons["Remove"]); appears(asks, "the question after a swipe"); asks.buttons["Close"].tap()
        XCTAssertTrue(asks.waitForNonExistence(timeout: 5)); appears(device, "the device, still there")
        tap(app.buttons["Options for Workshop desktop"]); tap(app.buttons["Remove…"]); appears(asks, "the question from the menu")
    }

    /// A name you were still typing when you quit waits for you, and Return is how you say yes to it.
    func testReturnUsesANameThatWasWaiting() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "settings-name-waiting"
        app.launch()
        let name = app.textFields["Your Name"]
        appears(app.keyboards.firstMatch, "the keyboard, for the name that was waiting"); name.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Return puts the keyboard away")
        // One that is still waiting would bring the keyboard up again.
        tap(app.buttons["Close Settings"]); tap(app.buttons["Settings"]); appears(name, "your name")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 3), "the name was never saved")
        XCTAssertEqual(name.value as? String, "Samantha")
    }

    func testJoinTalkLeaveAndComeBack() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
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
        backToList()
        tap(app.buttons["New Group"])
        tap(app.buttons["Join with a Link"])
        let field = app.textFields["Paste your link"]
        appears(field, "a place for the link")
        field.tap(); field.typeText(link)
        appears(app.staticTexts["Robin invited you to Tiny Kart"], "the invitation")
        keep("join")
        app.buttons["Join"].tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        // A simulator that has just started takes a while to ask.
        appears(permission, "notification permission once a friend can answer", within: 60)
        permission.buttons["Allow"].tap()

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

        // An answer that is only in a thread. The chat says so, and stays unread until the thread has been opened.
        say("Where does the windmill go?", in: box)
        hears("1 reply, 1 new")
        backToList()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch
        appears(row, "the list"); XCTAssertEqual(row.value as? String, "1 unread")
        row.tap()
        hears("1 reply, 1 new")
        element("Where does the windmill go?").tap()
        hears("Beside the last corner")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "you came to read")
        keep("thread")
        let reply = app.textViews["reply"]
        reply.tap(); reply.typeText("Then it can be a landmark")
        // On iOS 27, typing from a test hides the keyboard. The next touch brings it back, and what it was on moves away.
        let also = app.descendants(matching: .any)["Also send to chat"].firstMatch
        tap(also); if also.value as? String != "On" { also.tap() }
        XCTAssertEqual(also.value as? String, "On")
        app.buttons["Send"].tap()
        hears("Then it can be a landmark")
        XCTAssertEqual(reply.value as? String, "", "the box empties")
        back()
        hears("replying to You, Where does the windmill go?, Then it can be a landmark")
        hears("2 replies"); XCTAssertFalse(element("1 new").exists)
        keep("thread-and-chat")
        // A long press replies too, with the keyboard up.
        element("Yes, it is fixed").press(forDuration: 1)
        tap(app.buttons["Reply in Thread"])
        appears(reply, "the thread"); appears(app.keyboards.firstMatch, "the keyboard")
        reply.typeText("Thank you")
        back(); backToList()
        appears(row, "the list"); XCTAssertEqual(row.value as? String, "", "everything has been read")
        row.tap()
        appears(box, "the chat, not the thread")

        // Agents wait for their name. Chat Info can change that, and then a button beside Send has them wait again.
        let hush = app.buttons["Ask Agents to Wait for Their Name"]
        XCTAssertFalse(hush.exists)
        app.navigationBars.buttons["Chat Info"].firstMatch.tap()
        let waits = app.switches["Agents Wait for Their Name"].firstMatch
        appears(waits, "the switch")
        XCTAssertEqual(waits.value as? String, "1")
        waits.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        app.buttons["Close Chat Info"].tap()
        hears("Sam let agents answer without their name")
        keep("agents-by-themselves")
        tap(hush)
        hears("Sam asked agents to wait for their name")
        XCTAssertFalse(hush.exists)

        // Robin sends a picture and a file. The picture opens large, and the file in iOS's own preview.
        say("Show me the corner", in: box)
        let corner = element("Picture, corner.png")
        appears(corner, "Robin’s picture")
        corner.tap()
        appears(app.buttons["Close"], "the picture, large")
        let large = app.images["Picture, corner.png"]
        appears(large, "the picture, large"); keep("picture")
        large.doubleTap()
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5), "up close there is only the picture"); keep("picture-close")
        large.doubleTap()
        tap(app.buttons["Share"].firstMatch)
        appears(app.otherElements["ActivityListView"], "the share sheet"); keep("picture-share")
        // Only now does iOS ask whether Hilltop may add to the library.
        tap(app.descendants(matching: .any)["Save Image"].firstMatch)
        let asks = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        appears(asks, "iOS’s question"); keep("picture-save", of: XCUIScreen.main.screenshot())
        XCTAssertTrue(asks.staticTexts["Save pictures from your chats to your library."].exists)
        asks.buttons["Allow"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForNonExistence(timeout: 10), "the share sheet closes")
        tap(app.buttons["Close"].firstMatch)
        XCTAssertTrue(large.waitForNonExistence(timeout: 5)); appears(box, "the chat")
        corner.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.97)).tap()
        let preview = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'laps'")).firstMatch
        appears(preview, "the preview"); keep("file")
        let done = app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"].firstMatch
        // iOS misses the first tap when it comes while the preview is still opening.
        done.tap(); if !preview.waitForNonExistence(timeout: 5) { done.tap() }
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5)); appears(box, "the chat")

        // A JPEG photo from the library goes whole, with its metadata intact. Robin looks inside.
        choosePhoto(taken: "July 04"); app.buttons["Send"].tap()
        hears("with the place, with the time")
        keep("photo-sent")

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
        app.buttons["Add People"].firstMatch.tap()
        tap(app.buttons["Share Link"])
        appears(app.otherElements["ActivityListView"], "the share sheet")
        keep("share")
        app.terminate(); app.launch()

        // The title leads to everyone in the group, and to leaving it.
        appears(box, "the chat")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart, '")).firstMatch)
        appears(app.buttons["Close Group Info"], "the group"); keep("info")
        app.swipeUp(); tap(app.buttons["Leave Group"].firstMatch); tap(app.alerts.buttons["Leave Group"])
        appears(app.buttons["Delete Group"], "the end of the group")
        keep("left")
    }

    /// Answered where it shows, with Hilltop closed. iOS opens it unseen, and the words go to the chat.
    func testAnsweringANotification() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let given = ProcessInfo.processInfo.environment, springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"], name = app.textFields["Your name"], box = app.textViews["message"]
        tap(field); field.typeText(link)
        appears(app.staticTexts["Robin invited you to Tiny Kart"], "the invitation")
        tap(name); name.typeText("Sam"); app.buttons["Join"].tap()
        appears(springboard.alerts.firstMatch, "notification permission", within: 60); springboard.alerts.firstMatch.buttons["Allow"].tap()
        appears(box, "the chat")
        say("Back in a minute", in: box)
        backToList()
        let notice = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Said while you were away'")).firstMatch
        appears(notice, "the notification"); keep("banner", of: XCUIScreen.main.screenshot())
        XCTAssertTrue(notice.waitForNonExistence(timeout: 15), "the banner goes")
        app.terminate()

        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0)).press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)))
        appears(notice, "the notification, later")
        // Notification Center has to come to rest first. A long press from a test does nothing here, so this swipes and chooses View, which opens the same thing.
        _ = springboard.staticTexts["never there"].waitForExistence(timeout: 1.5)
        let place = notice.frame, row = springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 0, dy: place.midY))
        row.withOffset(CGVector(dx: place.maxX - 60, dy: 0)).press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: place.midX - 60, dy: 0)))
        tap(springboard.buttons["View"].firstMatch)
        appears(springboard.keyboards.firstMatch, "a place to write"); springboard.typeText("Answered from the notification")
        keep("answering", of: XCUIScreen.main.screenshot())
        tap(springboard.buttons["Send"].firstMatch)
        // Robin answers only what arrived, so it went while Hilltop was closed.
        _ = springboard.staticTexts["never there"].waitForExistence(timeout: 8)
        app.launchEnvironment["HILLTOP_USE_SERVER"] = nil
        app.activate()
        if !box.waitForExistence(timeout: 3) { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch.tap() }
        hears("Answered from the notification"); hears("Got your answer"); keep("after-answering")
        func times(_ words: String) -> Int { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT label BEGINSWITH 'Tiny Kart. '", words)).count }
        XCTAssertEqual(times("Answered from the notification"), times("Back in a minute"), "it's there once")
    }

    /// An agent asks with pictures. One is chosen, then another from up close, then a note goes with it, and the agent closes it.
    func testAnsweringAQuestion() throws {
        continueAfterFailure = false
        let given = ProcessInfo.processInfo.environment
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"]; tap(field); field.typeText(link)
        let name = app.textFields["Your name"]; tap(name); name.typeText("Sam")
        tap(app.buttons["Join"])
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 30) { permission.buttons["Allow"].tap() }
        say("Finch may ask me", in: app.textViews["message"])
        func choice(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ", with a picture")).firstMatch }
        appears(choice("Pixel"), "the question"); hears("Question: Which look for the start screen?")
        app.swipeUp(); keep("question")

        // Pressing the words only marks, and doing it again takes the mark away. The list asks for as long as nobody has answered.
        func press(_ it: XCUIElement) { it.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap() }
        func inView(_ button: String) { appears(app.buttons[button], button); XCTAssertLessThan(rest(app.buttons[button]).maxY, app.textViews["message"].frame.minY, "\(button) is above the message box"); XCTAssertTrue(app.buttons[button].isHittable, "a finger finds it with VoiceOver") }
        press(choice("Pixel")); XCTAssertTrue(choice("Pixel").wait(for: \.isSelected, toEqual: true, timeout: 5)); XCTAssertFalse(choice("Pixel").label.contains("chosen by You"))
        inView("Answer"); keep("question-marked")
        press(choice("Pixel")); XCTAssertTrue(choice("Pixel").wait(for: \.isSelected, toEqual: false, timeout: 5))
        backToList()
        let row = app.buttons.matching(NSPredicate(format: "label == 'Tiny Kart. Asks you: Which look for the start screen?'")).firstMatch
        appears(row, "who asks, in the list"); keep("question-list"); row.tap()

        // Its picture opens large, with the others beside it.
        appears(choice("Pixel"), "the question"); choice("Pixel").coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        appears(app.buttons["Choose Pixel"], "the picture, large"); app.swipeRight(); appears(app.buttons["Choose Painterly"], "the one before it"); keep("question-picture")
        app.buttons["Choose Painterly"].tap()
        XCTAssertTrue(choice("Painterly").wait(for: \.isSelected, toEqual: true, timeout: 5))
        let note = app.textViews["Add a note"]; appears(note, "the field"); tap(note); appears(app.keyboards.firstMatch, "the keyboard"); note.typeText("With bolder shapes"); keep("question-note")
        inView("Answer"); tap(app.buttons["Answer"]); XCTAssertTrue(app.buttons["Change Answer"].waitForExistence(timeout: 5)); XCTAssertTrue(choice("Painterly").label.contains("chosen by You")); keep("question-chosen")
        hears("Went with Painterly. The bold shapes go on the menu.")
        XCTAssertFalse(app.buttons["Change Answer"].exists); keep("question-closed")
        backToList(); XCTAssertFalse(row.exists)
    }

    /// Three questions on one card, answered in two goes, and then news with a button.
    func testSeveralQuestionsAndNews() throws {
        continueAfterFailure = false
        let given = ProcessInfo.processInfo.environment
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"]; tap(field); field.typeText(link)
        let name = app.textFields["Your name"]; tap(name); name.typeText("Sam")
        tap(app.buttons["Join"])
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 30) { permission.buttons["Allow"].tap() }
        say("Finch may ask three things", in: app.textViews["message"])
        func choice(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
        func note(_ question: String) -> XCUIElement { app.textViews.matching(NSPredicate(format: "label ENDSWITH %@", question)).firstMatch }
        appears(choice("Painterly"), "the questions"); hears("3 questions: Three things before Friday"); app.swipeUp()

        tap(choice("Painterly")); XCTAssertTrue(choice("Painterly").wait(for: \.isSelected, toEqual: true, timeout: 5))
        appears(app.staticTexts["1 of 3"], "how many so far"); keep("set-marked")
        tap(note("Which look?")); appears(app.keyboards.firstMatch, "the keyboard"); note("Which look?").typeText("With bolder shapes"); keep("set-note")
        tap(choice("Move them")); appears(app.staticTexts["2 of 3"], "two of them")
        tap(app.buttons["Answer"]); appears(app.buttons["Change Answers"], "what was answered"); XCTAssertTrue(choice("Move them").label.contains("chosen by You")); keep("set-some")

        let corner = note("What is the last corner called?"); tap(corner); corner.typeText("Lantern Corner"); keep("set-last")
        tap(app.buttons["Answer"])
        let open = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'See What’s New, opens example.org'")).firstMatch
        appears(open, "the news"); XCTAssertTrue(open.isHittable, "a finger finds its button with VoiceOver"); hears("Tiny Kart 0.4 is out"); keep("news")
        XCTAssertTrue(app.buttons["Change Answers"].exists)
    }

    /// Robin starts a second chat beside the one you're in, you join it by writing, and later you're removed while you look at it.
    func testAChatBecomesAGroup() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let given = ProcessInfo.processInfo.environment
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"], name = app.textFields["Your name"], box = app.textViews["message"], permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        tap(field); field.typeText(link)
        appears(app.staticTexts["Robin invited you to Tiny Kart"], "the invitation")
        tap(name); name.typeText("Sam"); app.buttons["Join"].tap()
        appears(permission, "notification permission", within: 60); permission.buttons["Allow"].tap()
        appears(box, "the chat")

        // The chat you're in gets a new heading, and keeps what was said.
        say("Sound needs its own chat", in: box)
        let started = app.buttons["Robin started Sound"]
        appears(started, "the line about the new chat")
        appears(app.buttons["General, Tiny Kart"], "the first chat, in its group"); hears("The track editor lands this week.")
        started.tap()
        hears("The engine loop clicks at the end."); appears(app.buttons["Join"], "a way in"); keep("looking-inside")
        XCTAssertFalse(app.staticTexts["Sam joined"].exists)
        say("I can hear it too", in: box)
        hears("Good ears"); appears(app.staticTexts["Sam joined"], "the line that says so")
        XCTAssertFalse(app.buttons["Join"].exists)
        backToList()
        appears(app.buttons["Tiny Kart. 2 people, 1 agent"], "the group"); for one in ["General", "Sound"] { appears(app.buttons[one], one) }
        keep("group")
        // Its icon is for everyone in it, so Robin sees what you choose, and you see what Robin does.
        app.buttons["Tiny Kart. 2 people, 1 agent"].tap()
        let icon = app.buttons["Change Group Icon"]
        tap(icon); tap(app.buttons["Pink"])
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "Pink", timeout: 10), "it is \(icon.value ?? "")")
        tap(app.buttons["Close Group Info"]); tap(app.buttons["Sound"])
        appears(box, "the chat again"); _ = rest(box)
        say("Is the group pink?", in: box); hears("Pink it is")
        tap(app.buttons["Sound, Tiny Kart"])
        XCTAssertTrue(icon.wait(for: \.stringValue, toEqual: "Picture", timeout: 20), "it is \(icon.value ?? "")"); keep("group-picture-from-robin")
        tap(app.buttons["Close Group Info"]); appears(box, "the chat again"); _ = rest(box)

        // Out of the group, while its chat is open. It stays that way after a restart, until you delete it.
        say("That was all from me", in: box)
        appears(app.staticTexts["You were removed from this group."], "why you can't write"); XCTAssertFalse(box.exists)
        app.terminate(); app.launchEnvironment["HILLTOP_USE_SERVER"] = nil; app.launch()
        appears(app.staticTexts["You were removed from this group."], "why, after a restart"); keep("removed")
        tap(app.buttons["Delete Group"])
        appears(app.staticTexts["Welcome to Hilltop"], "the welcome, with nothing left")
    }

    /// A photo and a page go into a chat from their own apps, while Hilltop is closed.
    func testSharingFromAnotherApp() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let given = ProcessInfo.processInfo.environment, springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        guard let link = given["HILLTOP_LINK"], let server = given["HILLTOP_USE_SERVER"] else { throw XCTSkip("Run this with scripts/live-check.sh") }
        app.launchEnvironment["HILLTOP_USE_SERVER"] = server
        app.launch()
        tap(app.buttons["Have a link? Join a chat"])
        let field = app.textFields["Paste your link"], name = app.textFields["Your name"], box = app.textViews["message"]
        tap(field); field.typeText(link)
        appears(app.staticTexts["Robin invited you to Tiny Kart"], "the invitation")
        tap(name); name.typeText("Sam"); app.buttons["Join"].tap()
        if springboard.alerts.firstMatch.waitForExistence(timeout: 5) { springboard.alerts.firstMatch.buttons["Allow"].tap() }
        appears(box, "the chat")
        app.terminate()

        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        let photo = photos.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo, July 04'")).firstMatch, button = photos.buttons["Share"].firstMatch
        // Photos opens where it was left, and that can be this photo, or Collections.
        let library = photos.buttons["Library"].firstMatch
        for _ in 0..<2 where !button.waitForExistence(timeout: 3) {
            if library.exists, !library.isSelected { library.tap() }
            appears(photo, "the photo"); photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // The first time, a page about what's new covers everything. A test can't see its button.
            if !button.waitForExistence(timeout: 5) { photos.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.925)).tap() }
        }
        tap(button)
        share(photos, words: "From the photos", "share-photo")

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch(); safari.open(URL(string: server)!)
        keep("safari", of: XCUIScreen.main.screenshot())
        let sharing = safari.buttons["Share"].firstMatch
        // Safari shows its buttons a moment before they answer.
        for _ in 0..<3 where !sharing.waitForExistence(timeout: 3) { tap(safari.buttons["MoreMenuButton"].firstMatch) }
        keep("safari-menu", of: XCUIScreen.main.screenshot()); tap(sharing)
        share(safari, words: "A page", "share-page")

        app.launchEnvironment["HILLTOP_USE_SERVER"] = nil
        app.launch()
        if !box.waitForExistence(timeout: 3) { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch.tap() }
        hears("From the photos"); hears("with the place, with the time"); hears("A page"); keep("after-sharing")
    }

    /// Picks Hilltop in the share sheet that is coming, adds words and sends. The only chat there is needs no picking.
    private func share(_ from: XCUIApplication, words: String, _ name: String) {
        let hilltop = from.cells.matching(NSPredicate(format: "label == 'Hilltop'")).firstMatch
        _ = hilltop.waitForExistence(timeout: 10); keep(name + "-menu", of: XCUIScreen.main.screenshot())
        tap(hilltop)
        let message = from.textFields["Message"].firstMatch
        appears(message, "the sheet"); keep(name, of: XCUIScreen.main.screenshot())
        message.tap(); message.typeText(words); keep(name + "-words", of: XCUIScreen.main.screenshot())
        from.buttons["Send"].tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 10), "the sheet goes")
    }

    /// Formatting shows as you type, also from the buttons above the keyboard, and goes with the message.
    func testEditingAndAnsweringAnAgent() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "chat"
        app.launch()
        element("Second one it is").press(forDuration: 1)
        tap(app.buttons["Edit"])
        appears(app.buttons["Save"], "the message in the box"); appears(app.keyboards.firstMatch, "the keyboard")
        let box = app.textViews["edit message"].exists ? app.textViews["edit message"] : app.textViews["message"]
        box.typeText(" Tonight?")
        app.buttons["Save"].tap()
        hears("Edited, Second one it is. @Wren, can you update the tuning? Tonight?")
        XCTAssertEqual(app.textViews["message"].value as? String, "", "the box is empty again")
        // An agent's thread begins with its name, and one press takes it out.
        element("Agreed. Build 48").press(forDuration: 1)
        tap(app.buttons["Reply in Thread"])
        let reply = app.textViews["reply"]
        appears(reply, "the thread"); XCTAssertEqual(reply.value as? String, "@Juniper "); XCTAssertFalse(app.buttons["Send"].isEnabled)
        reply.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(reply.value as? String, "")
        back()
    }

    func testFormattingShowsAsYouWrite() throws {
        app.launchEnvironment["HILLTOP_SCENE"] = "chat"; app.launch()
        let box = app.textViews["message"], bold = app.buttons["Bold"], keyboard = app.keyboards.firstMatch
        appears(box, "the chat"); XCTAssertFalse(bold.exists, "the buttons come with the keyboard")
        box.tap(); appears(bold, "the buttons"); appears(keyboard, "the keyboard")
        XCTAssertLessThanOrEqual(bold.frame.maxY, keyboard.frame.minY); XCTAssertTrue(bold.isHittable)
        func wrote(_ words: String, _ what: String) { XCTAssertEqual(box.value as? String, words, what) }
        box.typeText("The corner is **much** "); wrote("The corner is much ", "the symbols step aside")
        bold.tap(); XCTAssertTrue(bold.isSelected); box.typeText("better"); bold.tap(); XCTAssertFalse(bold.isSelected)
        box.typeText("\n"); tap(app.buttons["Numbered List"]); XCTAssertTrue(app.buttons["Numbered List"].isSelected)
        box.typeText("Raise the grip\nMove the gate\n\n"); XCTAssertFalse(app.buttons["Numbered List"].isSelected, "an empty item ends the list")
        let list = "The corner is much better\n1.\tRaise the grip\n2.\tMove the gate\n"
        wrote(list, "the keyboard’s own Return goes on with the list")

        // Asking where a link goes takes the place of the buttons, and the keyboard stays.
        box.typeText("See "); tap(app.buttons["Link"])
        let address = app.textFields["Address"]
        appears(address, "a place for the address"); XCTAssertFalse(bold.exists); XCTAssertTrue(keyboard.exists)
        XCTAssertFalse(app.buttons["Add Link"].isEnabled)
        address.typeText("example.org/plan"); keep("link-address"); app.buttons["Add Link"].tap()
        appears(bold, "the buttons"); XCTAssertTrue(keyboard.exists)
        box.typeText(" first"); wrote(list + "See https://example.org/plan first", "the link, and words after it"); keep("writing")
        bold.tap(); XCTAssertTrue(bold.isSelected)
        // The simulator puts its keyboard away while it types, and the box moves as it comes back.
        let send = app.buttons["Send"]; _ = rest(send); send.tap()
        hears("Move the gate"); wrote("", "the box empties")
        XCTAssertTrue(bold.wait(for: \.isSelected, toEqual: false, timeout: 5), "nothing is on in an empty box"); keep("written")
    }

    func testBigChatInfo() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "decisions-50"
        app.launchEnvironment["HILLTOP_LOOK"] = "dark"
        app.launch()
        let all = app.buttons["Show All Members"]
        appears(all, "the roster preview")
        XCTAssertLessThan(app.buttons["Decisions"].frame.minY, app.buttons["Pictures, Files and Links"].frame.minY)
        keep("compact")
        tap(all)
        appears(app.buttons["Show Fewer Members"], "the whole roster")
        app.swipeUp()
        keep("expanded")
        tap(app.buttons["Show Fewer Members"])
        appears(all, "the roster preview")
        keep("collapsed")
    }

    func testDecisions() throws {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "decisions-group"
        app.launch()
        appears(app.navigationBars["Group Info"], "the group")
        tap(app.buttons["Chat Info, Track Art"])
        appears(app.navigationBars["Chat Info"], "the chat")
        keep("group-chat-info")
        tap(app.buttons["Decisions"])
        let page = app.navigationBars["Decisions"]
        appears(page, "the conclusions")
        keep("decisions")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep the lighthouse.'")).firstMatch)
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        appears(element("Last turn"), "the question in the chat")
        keep("decision-chat")
        tap(app.buttons["Chat Info"].firstMatch)
        tap(app.buttons["Decisions"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Widen the exit by one kart.'")).firstMatch)
        appears(app.navigationBars["Thread"], "the original thread")
        appears(element("Track width"), "the question in the thread")
        keep("decision-thread")
    }

    /// A picture in Chat Info goes to its message, in its thread or a long way back.
    func testGoingToWhatWasShared() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "shared-info"; app.launch()
        let row = app.buttons["Pictures, Files and Links"], tiles = app.buttons.matching(NSPredicate(format: "label MATCHES '^[a-z]+[.]png, .*'")), title = app.navigationBars["Pictures, Files and Links"]
        tap(row); appears(title, "the page"); keep("shared")
        tiles.firstMatch.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Chat Info goes"); appears(element("The corner on lap 115"), "its message"); appears(app.navigationBars["Thread"], "its thread"); keep("shared-thread")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Chat Info"].firstMatch); appears(app.navigationBars["Chat Info"], "the front of Chat Info"); tap(row); appears(title, "the page")
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        let last = tiles.element(boundBy: tiles.count - 1); appears(last, "the oldest"); last.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Chat Info goes"); let first = element("The corner on lap 1."); appears(first, "the first message"); XCTAssertTrue(first.isHittable); keep("shared-far")
    }

    /// Pulling a message to the left opens its thread to reply. Everything else a finger does there goes on as before.
    func testPullingAMessageToReply() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "moving-code"; app.launch()
        let message = element("Try it with the wide one"), code = element("sideways"), box = app.textViews["message"], reply = app.textViews["reply"]
        func drag(_ it: XCUIElement, from x: Double, by dx: CGFloat, _ dy: CGFloat = 0, hold: Double = 0.05, up: CGFloat = 0.5) {
            let start = it.coordinate(withNormalizedOffset: CGVector(dx: x, dy: up)); start.press(forDuration: hold, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 300, thenHoldForDuration: 0.1)
        }
        func stays(_ what: String) { XCTAssertFalse(reply.waitForExistence(timeout: 1), what); XCTAssertTrue(box.exists, what); XCTAssertFalse(app.buttons["Reply in Thread"].exists, what) }
        appears(message, "the chat"); let place = message.frame
        drag(message, from: 0.7, by: -35); stays("not far enough"); XCTAssertEqual(rest(message), place, "it springs back")
        drag(message, from: 0.4, by: 120); stays("the other way"); XCTAssertEqual(rest(message), place)
        drag(message, from: 0.7, by: -60, 120); stays("a scroll that leans to the left"); if !isPad { XCTAssertGreaterThan(rest(message).minY, place.minY + 40, "the page went along") }; app.swipeUp()
        drag(code, from: 0.8, by: -200, up: 0.8); stays("code scrolls sideways"); drag(code, from: 0.8, by: -200, up: 0.8); stays("also at its end")
        message.press(forDuration: 1); appears(app.buttons["Reply in Thread"], "the menu"); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap(); XCTAssertTrue(app.buttons["Reply in Thread"].waitForNonExistence(timeout: 5))
        drag(message, from: 0.9, by: -160); appears(reply, "its thread"); appears(app.keyboards.firstMatch, "the keyboard, to reply"); keep("pulled")
        XCTAssertTrue(element("Try it with the wide one").exists)
        // In a thread there is nothing further to open.
        drag(element("Try it with the wide one"), from: 0.9, by: -160); XCTAssertTrue(app.navigationBars["Thread"].exists)
        back(); appears(box, "the chat"); XCTAssertEqual(rest(message).minX, place.minX, "in its place")
        guard !isWide else { return }
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.4)); edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 300, dy: 0)))
        appears(app.navigationBars["Hilltop"], "the list, from the edge")
    }

    /// A message taller than the screen shows the words you looked for.
    func testGoingToWordsFarDownInAMessage() throws {
        try XCTSkipIf(isPad, "nearly all of it fits there")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "tall"; app.launch()
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS 'The windmill goes'")).firstMatch
        tap(found); let tall = element("The windmill goes"); appears(tall, "the message")
        let row = rest(tall), middle = app.frame.height * 0.45; keep("tall")
        XCTAssertLessThan(row.minY, -200, "its beginning is above"); XCTAssertEqual((middle - row.minY) / row.height, 0.45, accuracy: 0.2, "the line shows, \(row)")
    }

    /// The button that goes to the end would cover the last line of a card.
    func testNothingCoversTheEndOfACard() {
        app.launchEnvironment["HILLTOP_SCENE"] = "ask-set"; app.launch()
        let latest = app.buttons["Latest"], answer = app.buttons["Answer"]; appears(answer, "the end of the card"); XCTAssertFalse(latest.exists)
        func pull(_ by: CGFloat) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.4))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: by)), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        pull(60); XCTAssertFalse(latest.waitForExistence(timeout: 1)); XCTAssertTrue(answer.isHittable); keep("near-the-end")
        pull(200); appears(latest, "further up")
    }

    /// What you send comes into view. If you scroll up while it's still going, you stay there when it has gone and when someone answers.
    func testYouStayWhereYouReadWhileSomethingGoes() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "sending"; app.launch()
        let box = app.textViews["message"], latest = app.buttons["Latest"], reading = element("Agreed. Build 48 passed")
        appears(box, "the chat"); app.swipeDown(); appears(latest, "the way back to the end")
        say("On its way", in: box)
        XCTAssertTrue(element("On its way").isHittable, "what you send comes into view"); XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
        app.swipeDown(); appears(latest, "the way back to the end")
        _ = app.staticTexts["never there"].waitForExistence(timeout: 1)
        let place = reading.frame
        appears(app.buttons["New Messages"], "an answer further down")
        XCTAssertEqual(reading.frame.minY, place.minY, accuracy: 1, "the chat moved"); keep("stayed")
    }

    /// Earlier messages come by themselves, above what you see, and a chat you come back to is where you left it.
    func testEarlierMessagesComeByThemselvesAndYouKeepYourPlace() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "many"; app.launchEnvironment["HILLTOP_TURNS"] = "20"; app.launch()
        let box = app.textViews["message"], latest = app.buttons["Latest"]
        func round(_ n: Int) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Round \(n).'")).firstMatch }
        appears(box, "the chat"); XCTAssertTrue(round(8).exists); XCTAssertFalse(round(6).exists, "no more than a page until you go there"); XCTAssertFalse(latest.exists)
        // This gets to a row the way VoiceOver does.
        round(8).press(forDuration: 0.05, thenDragTo: box)
        let place = round(8).frame
        appears(round(4), "earlier ones"); XCTAssertEqual(round(8).frame.minY, place.minY, accuracy: 1, "the chat moved"); keep("earlier")
        appears(latest, "the way back to the end")
        if !isWide { back(); tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch); appears(box, "the chat again") }
        XCTAssertEqual(round(8).frame.minY, place.minY, accuracy: 2, "what you were reading"); keep("came-back")
        for _ in 0..<12 where !round(0).exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(round(0).exists, "all the way to the first")
        latest.tap(); XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
    }

    /// The rest of a long block goes under what you're reading, also at the end of a chat, and is still there when you come back.
    func testALongBlockOpensDownAndStaysWhereYouLeftIt() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "folded"; app.launch()
        let box = app.textViews["message"], row = element("Here they are."), latest = app.buttons["Latest"]
        appears(box, "the chat"); appears(row, "the long block"); XCTAssertFalse(latest.exists)
        let folded = row.frame
        // A message is one element, so its button is found by where it is: above the last line.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: folded.midX, dy: folded.maxY - 52)).tap()
        appears(latest, "the way back to the end, which is further down now")
        XCTAssertGreaterThan(row.frame.height, folded.height + 1000, "all of it"); XCTAssertEqual(row.frame.minY, folded.minY, accuracy: 1, "its top stays"); keep("opened")
        if !isWide { back(); tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch); appears(box, "the chat again") }
        XCTAssertGreaterThan(row.frame.height, folded.height + 1000, "still open"); XCTAssertEqual(row.frame.minY, folded.minY, accuracy: 2, "where you left it"); keep("opened-came-back")
    }

    /// Someone says that a reply is coming. It goes when the time is up or the message takes its place, and it never moves what you’re reading.
    func testAReplyOnItsWay() throws {
        app.launchEnvironment["HILLTOP_SCENE"] = "replying-live"; app.launch()
        let finch = app.staticTexts["Finch (Robin’s agent) is replying"], juniper = app.staticTexts["Juniper (Lee’s agent) is replying"], latest = app.buttons["Latest"]
        appears(finch, "Finch"); XCTAssertTrue(finch.isHittable, "it comes into view"); XCTAssertFalse(latest.exists); keep("replying")
        XCTAssertTrue(finch.waitForNonExistence(timeout: 10), "the time is up")
        appears(finch, "Finch again"); let place = rest(finch)
        let answer = element("The new skid marks are in.")
        appears(answer, "the answer"); XCTAssertFalse(finch.exists, "it takes the place of the sign"); keep("replied")
        // On screen the two are two pixels apart. What accessibility says about each is rounded on top of that.
        XCTAssertEqual(rest(answer).minY, place.minY, accuracy: 2, "in the same place")
        // On an iPad the whole chat fits, so there is nowhere to scroll.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let reading = element("Agreed. Build 48 passed")
        app.swipeDown(); appears(latest, "the way back to the end")
        _ = app.staticTexts["never there"].waitForExistence(timeout: 1)
        let before = reading.frame
        appears(juniper, "Juniper"); XCTAssertEqual(reading.frame.minY, before.minY, accuracy: 1, "the chat moved")
        XCTAssertTrue(latest.exists, "nothing is new"); keep("replying-further-down")
        XCTAssertTrue(juniper.waitForNonExistence(timeout: 12), "the time is up"); XCTAssertEqual(reading.frame.minY, before.minY, accuracy: 1, "the chat moved")
    }

    func testMakeReaction() {
        continueAfterFailure = false
        app.launchEnvironment["HILLTOP_SCENE"] = "picture"
        app.launch()
        tap(app.buttons["Make Reaction"])
        let field = app.textFields["Reaction name"], add = app.buttons["Add and React"]
        appears(field, "the name")
        XCTAssertFalse(add.isEnabled)
        keep("art-make")
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.2)
        tap(field); field.typeText("Drift")
        XCTAssertTrue(add.isHittable)
        keep("art-crop")
        tap(add)
        let pill = app.buttons["Drift, you"].firstMatch
        appears(pill, "the reaction under the picture")
        keep("art-added")
        pill.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5))
        element("Three ways the corner").coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.1)).press(forDuration: 1)
        tap(app.buttons["Group Reactions"].firstMatch)
        let drift = element("Drift")
        appears(drift, "the group’s picker")
        keep("art-picker", of: XCUIScreen.main.screenshot())
        drift.tap()
        appears(pill, "the reaction on another message")
        keep("art-reused")
    }

    /// One press on an emoji adds yours or takes it off. Holding it says whose it is, and holding the message offers more.
    func testReacting() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "reactions"; app.launch()
        let three = app.buttons["👍, 3 people, including you"], two = app.buttons["👍, 2 people"], reply = app.textViews["reply"]
        // Only this message has three. The one that starts the thread has two as well.
        appears(three, "the emoji on Finch’s message"); XCTAssertTrue(three.isSelected); keep("reactions")
        let words = element("I replayed 200 laps"), place = words.frame, both = two.exists ? 1 : 0
        three.tap(); XCTAssertTrue(three.waitForNonExistence(timeout: 5), "yours is off")
        XCTAssertEqual(app.buttons.matching(identifier: "👍, 2 people").count, both + 1); XCTAssertFalse(reply.exists, "it doesn’t open the thread")
        XCTAssertEqual(words.frame, place, "nothing moved")
        app.buttons.matching(identifier: "👍, 2 people").allElementsBoundByIndex.last?.tap(); appears(three, "yours again")

        three.press(forDuration: 1)
        let remove = app.buttons["Remove 👍"]
        appears(remove, "what holding one offers"); keep("reactions-who", of: XCUIScreen.main.screenshot())
        remove.tap(); XCTAssertTrue(three.waitForNonExistence(timeout: 5), "yours is off")

        // The first one on a message, while you’re at the end.
        let last = element("Second one it is")
        last.press(forDuration: 1)
        let party = app.buttons["React 🎉"].firstMatch
        appears(party, "the quick row"); keep("react", of: XCUIScreen.main.screenshot()); party.tap()
        let yours = app.buttons["🎉, you"]
        appears(yours, "yours, on its message"); XCTAssertTrue(yours.isHittable, "it is in view"); XCTAssertFalse(app.buttons["Latest"].exists); keep("reacted")

        // Any other comes from iOS’s own keyboard, which goes away once you have chosen.
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(forDuration: 1); tap(app.buttons["More Emoji"].firstMatch)
        let keyboard = app.keyboards.firstMatch
        appears(keyboard, "the emoji keyboard"); _ = app.staticTexts["never there"].waitForExistence(timeout: 1); keep("react-keyboard", of: XCUIScreen.main.screenshot())
        let before = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', you'")).count
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "the keyboard goes away")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label ENDSWITH ', you'")).count, before + 1, "one more of yours"); keep("reacted-more")
    }

    /// Someone else’s emoji further down never moves what you’re reading, and is nothing new.
    func testReactionsWhileYouRead() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "reactions-live"; app.launch()
        let latest = app.buttons["Latest"], reading = element("Agreed. Build 48 passed")
        appears(reading, "the chat")
        // On an iPad the whole chat fits, so there is nowhere to scroll.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 130)), withVelocity: .slow, thenHoldForDuration: 0.3)
        appears(latest, "the way back to the end"); _ = app.staticTexts["never there"].waitForExistence(timeout: 1)
        let before = reading.frame
        appears(app.buttons["👍, Lee"], "Lee’s, further down"); XCTAssertEqual(reading.frame.minY, before.minY, accuracy: 1, "the chat moved")
        XCTAssertTrue(latest.exists, "nothing is new"); XCTAssertFalse(app.buttons["New Messages"].exists); keep("reacted-further-down")
    }

    /// What you add waits in the message box and can be taken out again. Nothing here needs iOS's permission.
    func testAddingPhotosAndFiles() throws {
        app.launchEnvironment["HILLTOP_SCENE"] = "thread"; app.launch()
        let box = app.textViews["reply"], remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove '"))
        appears(box, "the thread")
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        choosePhoto(); keep("photo-waiting")
        XCTAssertTrue(app.buttons["Send"].isEnabled, "a photo needs no words")
        remove.firstMatch.tap()
        XCTAssertTrue(remove.firstMatch.waitForNonExistence(timeout: 5)); XCTAssertFalse(app.buttons["Send"].isEnabled)

        tap(app.buttons["Attach Files"]); keep("add"); tap(app.buttons["Files"])
        let cancel = app.buttons["Cancel"].firstMatch
        appears(cancel, "iOS’s files"); keep("files")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5)); appears(box, "the thread")

        // An open Simulator shares its clipboard with the Mac, so this only runs without one.
        guard ProcessInfo.processInfo.environment["HILLTOP_PASTE"] != nil else { return }
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { UIColor.systemTeal.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) }
        box.tap(); box.press(forDuration: 1.2)
        tap(app.menuItems["Paste"].firstMatch)
        appears(remove.firstMatch, "the pasted picture"); keep("pasted")
        XCTAssertEqual(box.value as? String, "", "only the picture is pasted")
    }

    /// In the system's own picker. Its photos belong to another app, so they are tapped by their place on the screen.
    private func choosePhoto(taken day: String = "") {
        tap(app.buttons["Attach Files"]); tap(app.buttons["Photos"])
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, " + day)).firstMatch, done = app.buttons["Done"].firstMatch
        appears(photo, "the photos"); keep("picker")
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(done.wait(for: \.isEnabled, toEqual: true, timeout: 10), "the photo was never chosen")
        done.tap()
        appears(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove '")).firstMatch, "the photo in the message box")
    }

    /// Apple's own check that everything has a name, a kind and room for a finger, on made-up chats.
    /// Colors are tested with the palette, and large text with pictures. Apple's versions of those also stop at words passing under a bar.
    func testEveryoneCanUseIt() throws {
        var found: [String] = []
        for scene in ["welcome", "join", "list", "chat", "new-replies", "replying", "replying-thread-two", "reactions", "thread", "info", "new", "left", "settings", "sharing", "troubles", "waiting", "picture", "writing", "editing", "agents-answer", "ask-asked", "ask-several", "ask-viewer"] {
            app.launchEnvironment["HILLTOP_SCENE"] = scene
            app.launch()
            _ = app.staticTexts["never there"].waitForExistence(timeout: 1.5)
            // The keyboard is Apple's, and covers part of ours.
            if app.keyboards.firstMatch.exists {
                // From the page. A message being edited has a taller box above the keyboard.
                let top = scene == "editing" ? app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28)) : app.keyboards.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.3))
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
        // The keyboard takes a moment to come up, and the row to come in.
        func inReach(_ name: String) { XCTAssertTrue(app.buttons[name].wait(for: \.isHittable, toEqual: true, timeout: 10), "\(name) is in reach on its side") }
        appears(app.keyboards.firstMatch, "the keyboard"); inReach("Send")
        // One button shows the row there, and the keyboard stays.
        app.buttons["Formatting"].tap(); inReach("Code Block"); inReach("Send")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        keep("landscape", of: XCUIScreen.main.screenshot())
        XCTAssertEqual(found, [])
    }

    /// Words that scroll away must not show behind a title or a box you type in. Those look the same wherever the page is.
    /// The title of a chat or thread is left out. It is glass on purpose, and messages pass behind it.
    func testNothingShowsBehindTitles() throws {
        XCUIDevice.shared.orientation = .portrait
        var wrong: [String] = []
        for (look, size) in [(XCUIDevice.Appearance.light, "L"), (.dark, "AccessibilityXXXL")] {
            // Hilltop's own setting. A simulator that has never been dark doesn't turn dark when a test asks for it.
            app.launchEnvironment["HILLTOP_LOOK"] = look == .dark ? "dark" : "light"
            for scene in ["many", "thread-long", "full-list", "long-group", "settings"] {
                app.launchEnvironment["HILLTOP_SCENE"] = scene
                app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
                app.launch()
                _ = app.staticTexts["never there"].waitForExistence(timeout: 1.5)
                XCTAssertTrue(turns(look), "\(scene): the page never turned \(look == .dark ? "dark" : "light")")
                // A chat opens at its end, and everything else at its top.
                let talk = scene == "many" || scene == "thread-long", list = scene == "full-list", name = "scrolled-\(scene)-\(look == .light ? "light" : "dark")"
                if talk { app.swipeDown() } else if list, isWide { app.collectionViews.firstMatch.swipeUp() } else { app.swipeUp() }
                // An iPad has the list beside a chat, and a sheet in the middle. The bar is as wide as what it belongs to.
                let bar = app.navigationBars[["full-list": "Hilltop", "long-group": "Group Info", "settings": "Settings"][scene] ?? (scene == "many" ? "Tiny Kart" : "Thread")], box = talk ? app.textViews[scene == "many" ? "message" : "reply"] : app.searchFields.firstMatch
                let place = bar.frame, words = CGRect(x: place.minX, y: app.frame.height * 0.45, width: place.width, height: app.frame.height * 0.15)
                var parts = talk ? [] : [("title", place)]
                // The very edge of the glass catches some light from words beside it.
                if talk || list { parts.append(("box", box.frame.insetBy(dx: 2, dy: 2))) }
                let one = app.screenshot()
                keep(name, of: one)
                // Back the way it came, where there is always more.
                for distance in [23.0, 41] {
                    let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.maxX - place.width * 0.03, dy: app.frame.height * 0.6))
                    from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: talk ? -distance : distance)), withVelocity: .slow, thenHoldForDuration: 0.3)
                    _ = app.staticTexts["never there"].waitForExistence(timeout: 0.8)
                    let two = app.screenshot()
                    // Without these, a page that went away or stood still would look fine.
                    if !bar.exists || bar.frame != place { wrong.append("\(name): the page went away"); keep("\(name)-gone-\(Int(distance))", of: two); break }
                    if Self.changed(one.image, two.image, in: words) < 0.005 { wrong.append("\(name): nothing moved"); keep("\(name)-still-\(Int(distance))", of: two) }
                    for (what, frame) in parts {
                        let share = Self.changed(one.image, two.image, in: frame)
                        if share > 0.001 { wrong.append("\(name) \(what): \(Int((share * 1000).rounded()))‰"); keep("\(name)-moved-\(Int(distance))", of: two) }
                    }
                }
            }
        }
        XCTAssertEqual(wrong, [])
    }

    /// With the keyboard up there is less room, and what was said last still shows right above it.
    func testWordsShowAboveTheKeyboard() throws {
        for (scene, field) in [("chat", "message"), ("thread", "reply"), ("thread-long", "reply"), ("full-list", "")] {
            app.launchEnvironment["HILLTOP_SCENE"] = scene
            app.launch()
            let box = field.isEmpty ? app.searchFields.firstMatch : app.textViews[field]
            appears(box, scene); box.tap()
            appears(app.keyboards.firstMatch, "the keyboard")
            _ = app.staticTexts["never there"].waitForExistence(timeout: 1)
            let shot = app.screenshot(), above = CGRect(x: 16, y: box.frame.minY - 100, width: app.frame.width - 32, height: 80)
            keep("keyboard-\(scene)", of: shot)
            // A short thread starts under its title, and on a tall phone it ends before it gets to the keyboard.
            if scene == "thread" {
                let last = element("Let’s keep the old corner").frame
                XCTAssertGreaterThan(last.minY, 100, "\(scene): the last reply is under the title"); XCTAssertLessThan(last.maxY, box.frame.minY, "\(scene): the last reply is under the box")
            } else { XCTAssertGreaterThan(Self.inked(shot.image, in: above), 0.02, "\(scene): nothing shows above the keyboard") }
        }
    }

    /// The margin at the left shows only page.
    private func turns(_ look: XCUIDevice.Appearance) -> Bool {
        let margin = CGRect(x: 2, y: app.frame.midY, width: 8, height: 8), until = Date(timeIntervalSinceNow: 10)
        repeat {
            let bytes = Self.pixels(app.screenshot().image, in: margin), light = bytes.isEmpty ? 0 : bytes.reduce(0) { $0 + Int($1) } / bytes.count
            if look == .dark ? !bytes.isEmpty && light < 110 : light > 200 { return true }
            _ = app.staticTexts["never there"].waitForExistence(timeout: 0.3)
        } while Date() < until
        return false
    }

    /// How much of one part isn't plain page, from 0 to 1.
    private static func inked(_ image: UIImage, in part: CGRect) -> Double {
        let bytes = pixels(image, in: part)
        return bytes.isEmpty ? 0 : Double(stride(from: 0, to: bytes.count, by: 4).count { bytes[$0] < 160 }) / Double(bytes.count / 4)
    }

    /// How much of one part differs between two pictures, from 0 to 1. A glass button's shadow changes a little with the page, by about 12 of 255.
    private static func changed(_ one: UIImage, _ two: UIImage, in part: CGRect) -> Double {
        let a = pixels(one, in: part), b = pixels(two, in: part)
        guard !a.isEmpty, a.count == b.count else { return 1 }
        return Double(zip(a, b).count { abs(Int($0) - Int($1)) > 24 }) / Double(a.count)
    }
    private static func pixels(_ image: UIImage, in part: CGRect) -> [UInt8] {
        let box = CGRect(x: part.minX * image.scale, y: part.minY * image.scale, width: part.width * image.scale, height: part.height * image.scale).integral
        guard let cut = image.cgImage?.cropping(to: box) else { return [] }
        var bytes = [UInt8](repeating: 0, count: cut.width * cut.height * 4)
        CGContext(data: &bytes, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        return bytes
    }

    /// However you come back to the list, with the keyboard up or not, it still opens chats.
    func testTheListOpensChatsHoweverYouComeBack() throws {
        let box = app.textViews["message"], reply = app.textViews["reply"], row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart'")).firstMatch
        func open(_ scene: String) { app.launchEnvironment["HILLTOP_SCENE"] = scene; app.launch(); appears(scene == "list" ? row : scene == "reopened-thread" ? reply : box, scene) }
        func write(in field: XCUIElement) { tap(field); appears(app.keyboards.firstMatch, "the keyboard") }
        func swipeBack() { app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.3)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3))) }
        func stillOpens(_ how: String) {
            appears(row, "the list, \(how)"); row.tap()
            XCTAssertTrue(box.waitForExistence(timeout: 5), "the list no longer opens a chat, \(how)")
        }
        open("chat"); try XCTSkipIf(isWide, "the list never goes away")
        // Hilltop opens where you left it, so the chat can be there before the list has ever been seen.
        for scene in ["reopened", "chat"] {
            open(scene); write(in: box); back(); stillOpens("\(scene), going back with the keyboard up")
            open(scene); back(); stillOpens("\(scene), going back")
            open(scene); write(in: box); swipeBack(); stillOpens("\(scene), swiping back with the keyboard up")
            open(scene); swipeBack(); stillOpens("\(scene), swiping back")
        }
        open("chat"); tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart, '")).firstMatch); tap(app.buttons["Rename Group"]); write(in: app.textFields.firstMatch)
        tap(app.buttons["Close Group Info"]); appears(box, "the chat"); back(); stillOpens("after Group Info")

        open("reopened-thread"); write(in: reply); back(); appears(box, "the chat")
        element("Second one it is").tap(); appears(reply, "the thread of a message, after reopening in another one"); back(); appears(box, "the chat"); back(); stillOpens("going back from a thread")
        // The first chat of all, which brings the list with it.
        app.launchEnvironment["HILLTOP_SCENE"] = "welcome"; app.launch()
        write(in: app.textFields["Your name"]); app.typeText("Sam"); app.buttons["Start Chat"].tap(); write(in: box); back()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New chat'")).firstMatch)
        XCTAssertTrue(box.waitForExistence(timeout: 5), "the list no longer opens a chat, after starting the first one")

        open("list"); tap(app.buttons["Settings"]); write(in: app.textFields["Your Name"]); tap(app.buttons["Close Settings"]); stillOpens("after Settings")
        open("list"); tap(app.buttons["New Group"]); tap(app.buttons["Join with a Link"]); write(in: app.textFields["Paste your link"])
        tap(app.buttons["Close"]); stillOpens("after the join page")
        open("list"); write(in: app.searchFields.firstMatch); app.typeText("Tiny"); stillOpens("searching"); back(); stillOpens("after a search")
    }

    /// A long press in the list opens Chat Info over the chat, and Add People over the list. Leaving asks first, and like deleting it stays in the list.
    func testTheMenuOfAChatInTheList() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        func row(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + ". ")).firstMatch }
        func choose(_ choice: String, for title: String) {
            appears(row(title), title); row(title).press(forDuration: 1)
            if choice == "Add People" { keep("menu") }
            // On an iPad the open chat has buttons of the same name.
            tap(app.collectionViews.buttons[choice].firstMatch)
        }
        func closeAdding() { app.buttons["Close"].firstMatch.tap(); XCTAssertTrue(app.buttons["Share Link"].waitForNonExistence(timeout: 5)) }
        app.launchEnvironment["HILLTOP_SCENE"] = "list"; app.launch()
        for title in ["Mika", "Robot arm model", "Tiny Kart"] {
            choose("Chat Info", for: title)
            appears(app.buttons["Close Chat Info"], "Chat Info of \(title)")
            keep("menu-info")
            app.buttons["Close Chat Info"].tap()
            appears(app.navigationBars[title], title); backToList()
            choose("Add People", for: title)
            appears(app.buttons["Share Link"], "Add People, from \(title)"); keep("menu-add"); closeAdding()
            appears(row(title), "the list, where it was")
        }
        // Beside the list, a thread can cover the chat you choose.
        if isWide {
            for (choice, shown) in [("Add People", "Share Link"), ("Chat Info", "Close Chat Info")] {
                element("Second one it is").tap(); appears(app.textViews["reply"], "the thread")
                choose(choice, for: "Tiny Kart"); appears(app.buttons[shown], "\(choice) over a thread"); keep("menu-thread-\(choice)")
                if choice == "Add People" { closeAdding() } else { app.buttons[shown].tap() }
                if app.navigationBars["Thread"].exists { back() }
            }
        }
        choose("Leave Chat", for: "Mika")
        appears(app.alerts.firstMatch, "the question"); keep("menu-leave")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertFalse(row("Mika").label.contains("You left"))
        choose("Leave Chat", for: "Mika"); tap(app.alerts.buttons["Leave Chat"])
        let left = app.buttons["Mika. You left this chat."]
        appears(left, "the chat you left"); XCTAssertFalse(app.navigationBars["Mika"].exists, "without going to it")
        left.press(forDuration: 1); appears(app.buttons["Delete Chat"], "deleting"); XCTAssertFalse(app.buttons["Add People"].exists); keep("menu-left")
        app.buttons["Delete Chat"].tap()
        XCTAssertTrue(left.waitForNonExistence(timeout: 5)); appears(row("Tiny Kart"), "the rest of the list"); keep("menu-deleted")

        // One you're in can be pinned with a swipe, and one you left can be deleted there.
        let list = app.collectionViews
        row("Maps API").swipeLeft(); appears(list.buttons["Pin"], "pinning"); XCTAssertFalse(list.buttons["Delete"].exists); row("Maps API").swipeRight()
        choose("Leave Group", for: "Maps API"); tap(app.alerts.buttons["Leave Group"])
        let maps = row("Maps API"); appears(maps, "the next one you left")
        maps.swipeLeft(); appears(list.buttons["Delete"], "deleting"); XCTAssertFalse(list.buttons["Pin"].exists); keep("swipe-left")
        list.buttons["Delete"].tap(); XCTAssertTrue(maps.waitForNonExistence(timeout: 5)); appears(row("Tiny Kart"), "the rest"); keep("swipe-deleted")
    }

    /// A wide iPad window shows the list beside the chat, and a narrow one shows one thing at a time. An iPhone does that on its side too.
    func testTheSameChatStaysOpenAtEveryWidth() throws {
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        let box = app.textViews["message"], reply = app.textViews["reply"], row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch
        func shows(_ field: XCUIElement, _ words: String, wide: Bool, _ name: String) {
            appears(field, name); keep(name, of: XCUIScreen.main.screenshot())
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5), name)
            XCTAssertEqual(field.value as? String, words, "\(name): the words are still in the box")
            XCTAssertEqual(isWide, wide, name)
            XCTAssertEqual(app.navigationBars["Hilltop"].exists, wide, "\(name): the list is beside the chat only where there is room")
        }
        app.launchEnvironment["HILLTOP_SCENE"] = "chat"; app.launch()
        appears(box, "the chat"); if isPad { fillScreen() }
        box.tap(); box.typeText("Half a thought")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.windows.firstMatch.wait(for: \.frame.isLandscape, toEqual: true, timeout: 10))
        shows(box, "Half a thought", wide: isPad, "on-its-side")
        guard isPad else { return }

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mika. '")).firstMatch.tap(); appears(app.navigationBars["Mika"], "another chat beside the list")
        row.tap(); appears(app.navigationBars["Tiny Kart"], "the first chat again")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.windows.firstMatch.wait(for: \.frame.isLandscape, toEqual: false, timeout: 10))
        // Both windows end above the keyboard, which would cover the corner to drag.
        let full = app.windows.firstMatch.frame, small = CGPoint(x: 400, y: 780), large = CGPoint(x: full.maxX - 10, y: 780)
        try XCTSkipUnless(resize(to: small), "this iPad shows every app in full"); shows(box, "Half a thought", wide: false, "narrow")
        XCTAssertTrue(resize(to: large)); shows(box, "Half a thought", wide: true, "wide-again")
        element("Second one it is").tap(); appears(reply, "the thread"); reply.tap(); reply.typeText("And the rest")
        XCTAssertTrue(resize(to: small)); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard stays"); shows(reply, "And the rest", wide: false, "narrow-thread")
        back(); shows(box, "Half a thought", wide: false, "narrow-after-thread"); back(); appears(row, "the list"); row.tap(); appears(box, "the chat again")
        fillScreen(); shows(box, "Half a thought", wide: true, "wide-at-the-end")
    }

    /// Scrolled up, you keep your place when the window gets another layout, and what came in further down stays unread. At the end, you stay at the end.
    func testYouKeepYourPlaceAtEveryWidth() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HILLTOP_SCENE"] = "sending"; app.launch()
        let box = app.textViews["message"], latest = app.buttons["Latest"], new = app.buttons["New Messages"], reading = element("I replayed 200 laps"), newest = element("I can see both")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tiny Kart. '")).firstMatch
        appears(box, "the chat"); try XCTSkipUnless(isPad, "an iPhone has one layout"); fillScreen()
        let full = app.windows.firstMatch.frame, small = CGPoint(x: 400, y: 780), large = CGPoint(x: full.maxX - 10, y: 780)
        defer { fillScreen() }
        try XCTSkipUnless(resize(to: small), "this iPad shows every app in full"); XCTAssertTrue(resize(to: large))
        /// Drags the messages, not the list beside them.
        func scrollUp() {
            let window = app.windows.firstMatch, x = isWide ? 0.7 : 0.6
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.35)).press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.65)))
        }
        func reads(_ way: XCUIElement, _ name: String) {
            appears(way, "\(name): the way back to the end"); XCTAssertTrue(reading.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(name): the message you were reading"); keep(name, of: XCUIScreen.main.screenshot())
        }
        // The scene waits for something to be on its way, and for you to scroll up.
        say("On its way", in: box); scrollUp(); reads(latest, "place-before")
        appears(new, "an answer further down")
        XCTAssertEqual(row.value as? String, "1 unread")
        XCTAssertTrue(resize(to: small)); reads(new, "place-narrow")
        XCTAssertTrue(resize(to: large)); reads(new, "place-wide"); XCTAssertEqual(row.value as? String, "1 unread", "nobody has seen it")
        XCTAssertTrue(resize(to: small)); reads(new, "place-narrow-again")
        new.tap(); XCTAssertTrue(newest.wait(for: \.isHittable, toEqual: true, timeout: 5)); XCTAssertTrue(new.waitForNonExistence(timeout: 5))
        XCTAssertTrue(resize(to: large)); XCTAssertTrue(newest.isHittable, "at the end you stay there"); XCTAssertFalse(latest.exists || new.exists); XCTAssertEqual(row.value as? String, "", "it has been read"); keep("place-end", of: XCUIScreen.main.screenshot())
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// iPadOS remembers a window's size, also the one it had when a test stopped halfway.
    private func fillScreen() {
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
        if app.windows.firstMatch.frame.size != screen.size { _ = resize(to: CGPoint(x: screen.maxX - 1, y: screen.maxY - 1)) }
        XCTAssertTrue(isWide, "the window fills the screen")
    }
    /// Drags the corner of an iPad window, and says whether that changed its size.
    private func resize(to end: CGPoint) -> Bool {
        let window = app.windows.firstMatch.frame, screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        screen.withOffset(CGVector(dx: window.maxX - 12, dy: window.maxY - 12)).press(forDuration: 0.3, thenDragTo: screen.withOffset(CGVector(dx: end.x, dy: end.y)), withVelocity: .slow, thenHoldForDuration: 0.3)
        _ = app.staticTexts["never there"].waitForExistence(timeout: 2)
        return app.windows.firstMatch.frame.size != window.size
    }

    private func putAway() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
    }
    private func say(_ words: String, in box: XCUIElement) { box.tap(); box.typeText(words); app.buttons["Send"].tap(); hears(words) }
    /// On a wide screen the list stays beside the chat.
    private var isWide: Bool { let window = app.windows.firstMatch; return window.horizontalSizeClass == .regular && window.verticalSizeClass == .regular }
    private func back() { (isWide ? app.navigationBars.buttons["BackButton"].firstMatch : app.navigationBars.buttons.element(boundBy: 0)).tap() }
    private func backToList() { if !isWide { back() } }
    private func tap(_ it: XCUIElement) { appears(it, it.description); it.tap() }
    private func appears(_ it: XCUIElement, _ what: String, within time: TimeInterval = 15) { XCTAssertTrue(it.waitForExistence(timeout: time), "\(what) never came") }
    /// Where something is once the page has stopped gliding.
    private func rest(_ it: XCUIElement) -> CGRect {
        // A busy Mac can hold a frame for a moment, so it has to stay in place three times in a row.
        var place = it.frame, still = 0
        for _ in 0..<30 where still < 3 { _ = app.staticTexts["never there"].waitForExistence(timeout: 0.1); let now = it.frame; still = now == place ? still + 1 : 0; place = now }
        return place
    }
    /// A message is one element that reads who, what and when.
    private func hears(_ words: String) {
        XCTAssertTrue(element(words).waitForExistence(timeout: 20), "“\(words)” never came")
    }
    /// The list can be beside the chat, and shows the last thing said there too.
    private func element(_ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND NOT label BEGINSWITH 'Tiny Kart. '", words)).firstMatch }
    /// Going back from a thread never leaves the keyboard over the chat or its message box.
    func testGoingBackFromAThreadClearsTheKeyboard() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let box = app.textViews["message"], reply = app.textViews["reply"], keyboard = app.keyboards.firstMatch
        func swipeBack() {
            let edge = isWide ? app.navigationBars["Thread"].frame.minX + 4 : 4
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: edge, dy: app.frame.height * 0.35))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.35)))
        }
        func settled(_ what: String, lastMessage: String = "Second one it is", save: String? = nil) {
            appears(box, "\(what): the chat")
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "\(what): the keyboard stayed over the chat")
            XCTAssertTrue(box.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(what): the message box is covered")
            let last = element(lastMessage)
            appears(last, "\(what): the last message")
            XCTAssertLessThanOrEqual(last.frame.maxY, box.frame.minY, "\(what): the last message is under the box")
            if let save { keep(save) }
        }

        app.launchEnvironment["HILLTOP_SCENE"] = "chat"; app.launch()
        appears(box, "chat")

        // Scenario A1: keyboard up in chat -> tap message -> swipe back -> tap box again.
        box.tap(); appears(keyboard, "the keyboard")
        element("Second one it is").tap(); appears(reply, "the thread")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "opening a thread to read closes the chat keyboard")
        swipeBack()
        settled("swipe back after typing in chat", save: "swipe-back-after")
        // Tapping the message box afterward still raises the keyboard cleanly under the box.
        box.tap(); appears(keyboard, "the keyboard again")
        XCTAssertTrue(box.wait(for: \.isHittable, toEqual: true, timeout: 5), "the message box stays in reach above the keyboard")
        XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY, "the message box sits above the keyboard")
        XCTAssertLessThanOrEqual(element("Second one it is").frame.maxY, box.frame.minY, "the last message sits above the box")

        // Scenario C: keyboard up in chat -> tap message -> Back button.
        element("Second one it is").tap(); appears(reply, "the thread")
        back()
        settled("Back button after typing in chat")

        // Scenario B: keyboard down in chat -> tap message -> focus reply keyboard -> swipe back.
        element("Second one it is").tap(); appears(reply, "the thread")
        reply.tap(); appears(keyboard, "the thread keyboard")
        swipeBack()
        settled("swipe back from thread keyboard")

        // Scenario A3: keyboard up in chat -> tap message -> focus reply keyboard -> swipe back.
        box.tap(); appears(keyboard, "the keyboard")
        element("Second one it is").tap(); appears(reply, "the thread")
        reply.tap(); appears(keyboard, "the thread keyboard")
        swipeBack()
        settled("swipe back after typing in both chat and thread")

        // Scenario A4: keyboard up in chat -> long-press Reply in Thread -> keyboard up -> swipe back.
        box.tap(); appears(keyboard, "the keyboard")
        element("Second one it is").press(forDuration: 1); tap(app.buttons["Reply in Thread"])
        appears(reply, "the thread"); appears(keyboard, "the reply keyboard")
        swipeBack()
        settled("swipe back after Reply in Thread while chat keyboard was up")

        // Scenario A2: send a message (keyboard stays up) -> tap a message -> swipe back.
        say("Testing swipe back", in: box)
        element("Second one it is").tap(); appears(reply, "the thread")
        swipeBack()
        settled("swipe back after sending in chat", lastMessage: "Testing swipe back")
    }

    private func keep(_ name: String, of shot: XCUIScreenshot? = nil) {
        let picture = XCTAttachment(screenshot: shot ?? app.screenshot()); picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }
}

private extension XCUIElement { var stringValue: String { value as? String ?? "" } }
private extension CGRect { var isLandscape: Bool { width > height } }
