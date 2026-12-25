import SwiftUI
import XCTest
@testable import HilltopMeet

private actor RecordingRunner: CommandRunner {
    struct Call: Sendable {
        let arguments: [String]
        let input: String?
    }

    private(set) var calls: [Call] = []
    private var responses: [String] = []
    private var eventLines: [String] = []

    func enqueue(_ json: String) { responses.append(json) }
    func setEvents(_ lines: [String]) { eventLines = lines }

    func run(_ arguments: [String], input: String?) async throws -> Data {
        calls.append(Call(arguments: arguments, input: input))
        if responses.isEmpty { return Data("{}".utf8) }
        return Data(responses.removeFirst().utf8)
    }

    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> {
        AsyncStream { continuation in
            Task {
                for line in await self.eventLines {
                    continuation.yield(Data(line.utf8))
                }
                continuation.finish()
            }
        }
    }

    func lastCall() -> Call? { calls.last }
}

@MainActor final class DevicesTests: XCTestCase {

    // MARK: - Password Generator & Pairing Link Parsing

    func testPasswordGeneratorStrengthAndUniqueness() {
        let a = PasswordGenerator.generate()
        let b = PasswordGenerator.generate()
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.count, 23) // 4 * 5 + 3 hyphens
        XCTAssertEqual(a.split(separator: "-").count, 4)
        for ch in a where ch != "-" {
            XCTAssertFalse("0O1lI".contains(ch), "ambiguous character \(ch)")
        }
    }

    func testPairingLinkExtraction() {
        let secret = String(repeating: "A", count: 43)
        let plain = "https://chat.example.org/pair#\(secret)"
        XCTAssertEqual(PairingLink.extract(from: plain), plain)
        XCTAssertTrue(PairingLink.isWhole(plain))
        XCTAssertEqual(PairingLink.extract(from: "hilltop:\(plain)"), plain)
        XCTAssertEqual(PairingLink.extract(from: "hilltop://chat.example.org/pair#\(secret)"), plain)
        XCTAssertEqual(PairingLink.extract(from: "Scan this: \(plain) please"), plain)
        XCTAssertNil(PairingLink.extract(from: "https://chat.example.org/join#\(secret)"))
        XCTAssertNil(PairingLink.extract(from: "not a link"))
        XCTAssertFalse(PairingLink.isWhole("https://chat.example.org/pair#short"))
    }

    func testSignInTitleCopy() {
        XCTAssertEqual(ChatStore.signInTitle(forChatCount: 0), "Sign In")
        XCTAssertEqual(ChatStore.signInTitle(forChatCount: 1), "Sign In and Add 1 Chat")
        XCTAssertEqual(ChatStore.signInTitle(forChatCount: 14), "Sign In and Add 14 Chats")
    }

    // MARK: - CommandSource JSON & Stdin Safety

    func testCommandSourceAccountCreateAndSignInUseStdinJSON() async throws {
        let runner = RecordingRunner()
        let source = CommandSource(runner: runner)

        await runner.enqueue("""
        {"signed_in":true,"account_id":"acc1","username":"robin","home_server":"https://chat.example.org","device_id":"d1","device_name":"Mac","device_kind":"mac","vault_ver":1,"devices_rev":1}
        """)
        let created = try await source.createAccount(
            username: "robin", password: "my-super-secret-password",
            server: "https://chat.example.org", deviceName: "Robin’s Mac", deviceKind: "mac"
        )
        XCTAssertTrue(created.signedIn)
        XCTAssertEqual(created.username, "robin")

        let lastCreate = await runner.lastCall()
        let createCall = try XCTUnwrap(lastCreate)
        XCTAssertEqual(createCall.arguments, ["--json", "account", "create", "--from-json"])
        XCTAssertFalse(createCall.arguments.joined(separator: " ").contains("my-super-secret-password"))
        let createBody = try XCTUnwrap(createCall.input.flatMap { $0.data(using: .utf8) })
        let createJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: createBody) as? [String: String])
        XCTAssertEqual(createJSON["username"], "robin")
        XCTAssertEqual(createJSON["password"], "my-super-secret-password")
        XCTAssertEqual(createJSON["device_name"], "Robin’s Mac")
        XCTAssertEqual(createJSON["device_kind"], "mac")

        await runner.enqueue("""
        {"account":{"signed_in":true,"username":"robin","home_server":"https://chat.example.org"},"added_chats":3,"claimed_chats":2,"merged_chats":1}
        """)
        let signed = try await source.signIn(
            username: "robin", password: "another-secret-password",
            server: "https://chat.example.org", deviceName: "Robin’s Mac", deviceKind: "mac"
        )
        XCTAssertEqual(signed.addedChats, 3)
        XCTAssertEqual(signed.claimedChats, 2)
        XCTAssertEqual(signed.mergedChats, 1)
        let lastSignIn = await runner.lastCall()
        let signInCall = try XCTUnwrap(lastSignIn)
        XCTAssertEqual(signInCall.arguments, ["--json", "sign-in", "--from-json"])
        XCTAssertFalse(signInCall.arguments.joined(separator: " ").contains("another-secret-password"))
    }

    func testCommandSourceRemoveDeviceAndChangePasswordKeepSecretsOffArgs() async throws {
        let runner = RecordingRunner()
        let source = CommandSource(runner: runner)

        await runner.enqueue("""
        {"removed":"dev-2","devices_rev":4,"password_changed":true,"rotated_chats":1,"pending_rotations":0}
        """)
        let removed = try await source.removeDevice(id: "dev-2", password: "old-pw-secret", newPassword: "new-pw-secret")
        XCTAssertEqual(removed.removed, "dev-2")
        XCTAssertEqual(removed.passwordChanged, true)
        let lastRemove = await runner.lastCall()
        let call = try XCTUnwrap(lastRemove)
        XCTAssertEqual(call.arguments, ["--json", "remove-device", "--from-json"])
        XCTAssertFalse(call.arguments.joined(separator: " ").contains("old-pw-secret"))
        XCTAssertFalse(call.arguments.joined(separator: " ").contains("new-pw-secret"))
        let json = try XCTUnwrap(call.input.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] })
        XCTAssertEqual(json["device_id"], "dev-2")
        XCTAssertEqual(json["password"], "old-pw-secret")
        XCTAssertEqual(json["new_password"], "new-pw-secret")

        await runner.enqueue("""
        {"changed":true}
        """)
        try await source.changePassword(current: "cur-secret", new: "next-secret")
        let lastPW = await runner.lastCall()
        let pwCall = try XCTUnwrap(lastPW)
        XCTAssertEqual(pwCall.arguments, ["--json", "password", "--from-json"])
        XCTAssertFalse(pwCall.arguments.joined(separator: " ").contains("cur-secret"))
        XCTAssertFalse(pwCall.arguments.joined(separator: " ").contains("next-secret"))
    }

    func testCommandSourcePairingAndEmailKeepCodesOffArgs() async throws {
        let runner = RecordingRunner()
        let source = CommandSource(runner: runner)

        await runner.enqueue("""
        {"id":"p123","url":"https://chat.example.org/pair#secret","expires_at":1000}
        """)
        let session = try await source.startPairing()
        XCTAssertEqual(session.id, "p123")

        await runner.enqueue("""
        {"id":"p123","state":"requested","expires_at":1000,"device_name":"iPhone","device_kind":"iphone"}
        """)
        let status = try await source.pairingStatus(id: "p123")
        XCTAssertEqual(status.state, "requested")
        XCTAssertEqual(status.deviceName, "iPhone")
        let lastStatus = await runner.lastCall()
        let statusCall = try XCTUnwrap(lastStatus)
        XCTAssertEqual(statusCall.arguments, ["--json", "pair", "status", "-"])
        XCTAssertEqual(statusCall.input, "p123")

        await runner.enqueue("""
        {"device_id":"dev-9","devices_rev":2}
        """)
        let approved = try await source.approvePairing(id: "p123", deviceName: "iPhone")
        XCTAssertEqual(approved.deviceId, "dev-9")
        let lastApprove = await runner.lastCall()
        let approveCall = try XCTUnwrap(lastApprove)
        XCTAssertEqual(approveCall.arguments, ["--json", "pair", "approve", "--from-json"])
        XCTAssertFalse(approveCall.arguments.joined(separator: " ").contains("p123"))

        await runner.enqueue("""
        {"account":{"signed_in":true,"username":"robin"},"added_chats":1,"claimed_chats":0,"merged_chats":0}
        """)
        _ = try await source.joinPairing(url: "https://chat.example.org/pair#secret", deviceName: "iPhone", deviceKind: "iphone", timeoutSeconds: 120)
        let lastJoin = await runner.lastCall()
        let joinCall = try XCTUnwrap(lastJoin)
        XCTAssertEqual(joinCall.arguments, ["--json", "pair", "join", "--from-json", "--timeout", "120s"])
        XCTAssertFalse(joinCall.arguments.joined(separator: " ").contains("secret"))

        await runner.enqueue("""
        {"email":"robin@example.org","enabled":true}
        """)
        let email = try await source.confirmEmail("robin@example.org", code: "482910")
        XCTAssertEqual(email.email, "robin@example.org")
        let lastConfirm = await runner.lastCall()
        let confirmCall = try XCTUnwrap(lastConfirm)
        XCTAssertEqual(confirmCall.arguments, ["--json", "email", "confirm", "--from-json"])
        XCTAssertFalse(confirmCall.arguments.joined(separator: " ").contains("482910"))

        await runner.enqueue("""
        {"account":{"signed_in":true,"username":"robin"},"added_chats":2,"claimed_chats":0,"merged_chats":0}
        """)
        _ = try await source.finishPasswordReset(identifier: "robin@example.org", code: "654321", newPassword: "reset-secret-password", server: "https://chat.example.org", deviceName: "Mac", deviceKind: "mac")
        let lastReset = await runner.lastCall()
        let resetCall = try XCTUnwrap(lastReset)
        XCTAssertEqual(resetCall.arguments, ["--json", "reset-password", "finish", "--from-json"])
        XCTAssertFalse(resetCall.arguments.joined(separator: " ").contains("654321"))
        XCTAssertFalse(resetCall.arguments.joined(separator: " ").contains("reset-secret-password"))
    }

    func testCommandSourceDecodesNewEvents() async {
        let runner = RecordingRunner()
        await runner.setEvents([
            #"{"type":"device_removed","server":"https://chat.example.org"}"#,
            #"{"type":"vault_changed","server":"https://chat.example.org","vault_ver":7}"#,
            #"{"type":"pairing","server":"https://chat.example.org","pairing_id":"pair-abc"}"#,
            #"{"type":"devices_changed","server":"https://chat.example.org","devices_rev":5}"#,
        ])
        let source = CommandSource(runner: runner)
        var received: [ChatEvent] = []
        for await ev in source.events() {
            received.append(ev)
        }
        XCTAssertEqual(received, [
            .deviceRemoved(server: "https://chat.example.org"),
            .vaultChanged(server: "https://chat.example.org", vaultVer: 7),
            .pairing(server: "https://chat.example.org", pairingID: "pair-abc"),
            .devicesChanged(server: "https://chat.example.org", devicesRev: 5),
        ])
    }

    // MARK: - ChatStore State Transitions

    func testDeviceRemovedClearsStateAndReturnsToWelcome() async {
        let source = Sample.source()
        await source.configureAccount(username: "sam", email: "sam@example.org")
        let store = ChatStore(source: source)
        await store.load()
        XCTAssertFalse(store.isNew)
        XCTAssertTrue(store.isSignedIn)

        store.keep.drafts["kart"] = "unsent words"
        await source.emitSampleEvent(.deviceRemoved(server: "https://chat.example.org"))
        await store.apply(.deviceRemoved(server: "https://chat.example.org"))

        XCTAssertTrue(store.isNew)
        XCTAssertFalse(store.isSignedIn)
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertTrue(store.keep.drafts.isEmpty)
        XCTAssertNil(store.selection)
        XCTAssertTrue(store.devicesList.isEmpty)
        XCTAssertNil(store.emailStatus)
        XCTAssertNotNil(store.removalNotice)
    }

    func testDevicesChangedNoticesNewDevice() async {
        let source = Sample.source()
        await source.configureAccount(username: "sam")
        let store = ChatStore(source: source)
        await store.load()
        await store.refreshDevices()
        XCTAssertNil(store.deviceNotice)

        let ipad = DeviceInfo(id: "dev-ipad", name: "Sam’s iPad", kind: "ipad", createdAt: Sample.now.milliseconds, lastSeenAt: Sample.now.milliseconds, current: false)
        await source.simulateDeviceJoined(ipad)
        await store.apply(.devicesChanged(server: "https://chat.example.org", devicesRev: 2))

        XCTAssertEqual(store.devicesList.count, 4)
        XCTAssertEqual(store.deviceNotice, "New device added: Sam’s iPad.")
    }

    func testPairingEventWakesActiveSession() async {
        let source = Sample.source()
        await source.configureAccount(username: "sam")
        let store = ChatStore(source: source)
        await store.load()

        let session = await store.startPairing()
        let pid = try? XCTUnwrap(session?.id)
        XCTAssertNotNil(pid)
        guard let pid else { return }

        await source.simulatePairingRequest(id: pid, name: "Sam’s iPhone", kind: "iphone")
        await store.apply(.pairing(server: "https://chat.example.org", pairingID: pid))

        XCTAssertEqual(store.incomingPairingID, pid)
        XCTAssertEqual(store.incomingPairingSeq, 1)
        XCTAssertEqual(store.pairingStatus?.state, "requested")
        XCTAssertEqual(store.pairingStatus?.deviceName, "Sam’s iPhone")
    }

    func testAccountRecoveryEmailAndSignOut() async {
        let source = Sample.source()
        let store = ChatStore(source: source)
        await store.load()
        XCTAssertEqual(store.signInButtonTitle, "Sign In and Add 7 Chats")

        let outcome = await store.createAccount(username: "sam", password: PasswordGenerator.generate())
        XCTAssertEqual(outcome, .done)
        XCTAssertTrue(store.isSignedIn)
        let sent = await store.startAddEmail("sam@example.org")
        XCTAssertTrue(sent)

        let confirmed = await store.confirmEmail("sam@example.org", code: "123456")
        XCTAssertTrue(confirmed)
        XCTAssertEqual(store.emailStatus?.email, "sam@example.org")

        let out = await store.signOut()
        XCTAssertEqual(out?.signedOut, true)
        XCTAssertFalse(store.isSignedIn)
        XCTAssertTrue(store.isNew)
        XCTAssertNil(store.removalNotice)
        // The server says so as well, a moment later.
        await store.apply(.deviceRemoved(server: "https://chat.example.org"))
        XCTAssertNil(store.removalNotice)
        // Somebody else removing it is news.
        _ = await store.createAccount(username: "sam", password: PasswordGenerator.generate())
        await store.apply(.deviceRemoved(server: "https://chat.example.org"))
        XCTAssertNotNil(store.removalNotice)
    }

    // MARK: - Words that are only said when they are true

    func testSignOutSaysWhatHappensToYourChats() async {
        let source = Sample.source()
        let here = DeviceInfo(id: "dev-mac", name: "Sam’s Mac", kind: "mac", current: true)
        await source.configureAccount(username: "sam", devices: [here])
        let store = ChatStore(source: source)
        await store.load()
        await store.refreshAccount()
        XCTAssertTrue(store.signOutExplanation.hasPrefix("This is your only device."))

        await source.simulateDeviceJoined(DeviceInfo(id: "dev-ipad", name: "Sam’s iPad", kind: "ipad"))
        await store.apply(.devicesChanged(server: "https://chat.example.org", devicesRev: 2))
        XCTAssertTrue(store.signOutExplanation.contains("stay on your other devices"))

        // Offline, another device may have come or gone.
        await store.apply(.connection(server: "https://chat.example.org", online: false))
        XCTAssertFalse(store.signOutExplanation.contains("only device"))
        XCTAssertFalse(store.signOutExplanation.contains("stay on"))
    }

    func testWithoutAnAccountDevicesSaysWhereYourChatsAre() async {
        let store = ChatStore(source: Sample.source())
        await store.load()
        XCTAssertTrue(store.devicesIntroduction.hasPrefix("Your chats are only on this Mac."))

        var shared = Sample.kart
        shared.onOtherDevice = true
        let elsewhere = ChatStore(source: SampleSource(name: "Sam", chats: [shared]))
        await elsewhere.load()
        XCTAssertFalse(elsewhere.devicesIntroduction.contains("only"))

        let empty = ChatStore(source: SampleSource())
        await empty.load()
        XCTAssertFalse(empty.devicesIntroduction.contains("Your chats"))
    }

    func testTheCodeOpensTheApp() {
        let secret = String(repeating: "a", count: 43)
        for server in ["https://chat.example.org", "http://127.0.0.1:7845"] {
            let session = PairingSession(id: "p", url: "\(server)/pair#\(secret)", expiresAt: 0)
            XCTAssertTrue(session.code.hasPrefix("hilltop:"))
            XCTAssertEqual(PairingLink.extract(from: session.code), session.url)
            // As iOS hands it over.
            XCTAssertEqual(PairingLink.extract(from: session.code.replacingOccurrences(of: "#", with: "%23")), session.url)
        }
        XCTAssertEqual(ChatStore.link(in: "hilltop:https://chat.example.org/join%23\(secret)"), "https://chat.example.org/join#\(secret)")
    }

    func testTakenUsernameIsItsOwnOutcome() async {
        let source = Sample.source()
        await source.take(username: "robin")
        let store = ChatStore(source: source)
        await store.load()
        let outcome = await store.createAccount(username: "robin", password: "a password of mine")
        XCTAssertEqual(outcome, .usernameTaken)
        XCTAssertEqual(store.accountProblem, "That username is already taken.")
    }

    func testUsedInvitationLeadsToSigningIn() async {
        // On a new device it goes to the welcome screen's choices.
        let source = SampleSource()
        await source.offer(Sample.invitation, link: Sample.link)
        let fresh = ChatStore(source: source)
        await fresh.load()
        await fresh.open(link: Sample.link)
        XCTAssertNotNil(fresh.joining?.invitation)
        // Used while it was open here.
        await source.use(link: Sample.link)
        fresh.keep.name = "Robin"
        await fresh.join()
        XCTAssertEqual(fresh.joining?.used, true)
        XCTAssertNil(fresh.joining?.invitation)
        fresh.alreadyUse()
        XCTAssertNil(fresh.joining)
        XCTAssertEqual(fresh.arrivalMode, .menu)

        // With chats here, it opens the sheet that signs in and brings them along.
        let busy = Sample.source()
        await busy.use(link: Sample.link)
        let store = ChatStore(source: busy)
        await store.load()
        await store.open(link: Sample.link)
        XCTAssertEqual(store.joining?.used, true)
        store.alreadyUse()
        XCTAssertNil(store.joining)
        XCTAssertTrue(store.pendingPairingSheet)
    }

    @MainActor func testAUsedLinkYouPastedSaysWhy() async throws {
        let source = SampleSource(), link = "https://chat.example.org/join#" + String(repeating: "k", count: 43)
        await source.use(link: link)
        let store = ChatStore(source: source)
        await store.load()
        store.joining = .init(link: "")
        struct Screen: View { let store: ChatStore; var body: some View { if let joining = store.joining { JoinView(store: store, joining: joining) } } }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Screen(store: store))
        defer { window.close() }
        func field(_ view: NSView?) -> NSTextField? { view.flatMap { v in (v as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap { field($0) }.first } }
        func until(_ done: () -> Bool) async throws { for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(20)) } }
        try await until { field(window.contentView) != nil }
        let box = try XCTUnwrap(field(window.contentView))
        window.makeFirstResponder(box)
        try XCTUnwrap(box.currentEditor() as? NSTextView).insertText(link, replacementRange: NSRange(location: 0, length: 0))
        try await until { store.joining?.used == true }
        XCTAssertEqual(store.joining?.used, true)
        // The reason takes the place of the link.
        try await until { field(window.contentView)?.stringValue == "" }
        XCTAssertEqual(field(window.contentView)?.stringValue, "")
    }

    func testMemberDeviceNameDecodingAndPrintableSanitization() throws {
        let json = """
        {"seat":"s1","agent":"Wren","name":"Wren","label":"Wren (Sam's agent)","kind":"agent","mine":true,"state":"in","read_to":3,"device_id":"d1","device_name":"Mac\u{202E}Book"}
        """
        let member = try CommandSource.read(Data(json.utf8)) as Member
        XCTAssertEqual(member.deviceId, "d1")
        XCTAssertFalse(member.printable.deviceName?.contains("\u{202E}") ?? true)
        XCTAssertEqual(member.printable.deviceName, "Mac\u{FFFD}Book")
    }

    // MARK: - Round 1 Regression Tests

    func testAnExpiredCodeMakesWayForANewOne() async {
        let runner = RecordingRunner()
        let source = CommandSource(runner: runner)
        let store = ChatStore(source: source)
        store.account = AccountView(signedIn: true, username: "sam")
        store.activePairing = PairingSession(id: "pair-exp", url: "https://chat.example.org/pair#" + String(repeating: "a", count: 43), expiresAt: 1000)
        store.pairingStatus = PairingStatus(id: "pair-exp", state: "waiting", expiresAt: 1000)

        await runner.enqueue(#"{"error":{"code":"pairing_expired","message":"This pairing code expired. Start a new one."}}"#)
        await runner.enqueue(#"{"id":"pair-new","url":"https://chat.example.org/pair#new","expires_at":2000}"#)
        await store.pollPairingStatus(id: "pair-exp")

        XCTAssertEqual(store.activePairing?.id, "pair-new")
        XCTAssertEqual(store.pairingStatus?.state, "waiting")
        XCTAssertNil(store.accountProblem)

        // Also handles not_found, and says so when there is no new code to show
        store.activePairing = PairingSession(id: "pair-nf", url: "https://chat.example.org/pair#" + String(repeating: "b", count: 43), expiresAt: 1000)
        store.pairingStatus = PairingStatus(id: "pair-nf", state: "waiting", expiresAt: 1000)
        await runner.enqueue(#"{"error":{"code":"not_found","message":"Pairing session not found."}}"#)
        await runner.enqueue(#"{"error":{"code":"offline","message":"Hilltop could not reach the server."}}"#)
        await store.pollPairingStatus(id: "pair-nf")
        XCTAssertNil(store.activePairing)
        XCTAssertNil(store.pairingStatus)
        XCTAssertEqual(store.accountProblem, "Hilltop could not reach the server.")

        // Also handles device_removed
        await runner.enqueue(#"{"error":{"code":"device_removed","message":"Device removed."}}"#)
        store.activePairing = PairingSession(id: "pair-rm", url: "https://chat.example.org/pair#" + String(repeating: "c", count: 43), expiresAt: 1000)
        store.pairingStatus = PairingStatus(id: "pair-rm", state: "waiting", expiresAt: 1000)
        await store.pollPairingStatus(id: "pair-rm")
        XCTAssertFalse(store.isSignedIn)
        XCTAssertNil(store.activePairing)
        XCTAssertNotNil(store.removalNotice)
    }

    func testPairingJoinCancellationAndReentrancyGuard() async {
        let blocker = BlockingPairingRunner()
        let source = CommandSource(runner: blocker)
        let store = ChatStore(source: source)
        let secret = String(repeating: "x", count: 43)
        let link = "https://chat.example.org/pair#\(secret)"

        let first = Task { await store.joinWithPairing(url: link) }
        await blocker.waitUntilStarted()
        XCTAssertTrue(store.pairingJoinInFlight)
        XCTAssertTrue(store.accountBusy)

        // Second concurrent call is rejected by guard.
        let duplicate = await store.joinWithPairing(url: link)
        XCTAssertFalse(duplicate)
        let count = await blocker.startCount
        XCTAssertEqual(count, 1)

        // Cancel clears state immediately and prevents stale errors/sign-in.
        store.cancelPairingJoin()
        XCTAssertFalse(store.pairingJoinInFlight)
        XCTAssertFalse(store.accountBusy)

        // Simulate a late problem written after cancellation — should not overwrite accountProblem.
        store.accountProblem = "Keep this"
        let firstOK = await first.value
        XCTAssertFalse(firstOK)
        XCTAssertFalse(store.isSignedIn)
        XCTAssertEqual(store.accountProblem, "Keep this")
    }

    func testClearLocalAccountStateWipesFileShelfOfflineServersAndNotifications() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-wipe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let windowFile = tempDir.appendingPathComponent("app/window.json")
        let source = Sample.source()
        await source.configureAccount(username: "sam")
        let store = ChatStore(source: source, file: windowFile)
        let notifier = RecordingNotifier()
        store.notifier = notifier
        await store.load()

        // Create a waiting attachment file in store.room.
        let waitingID = UUID().uuidString
        let waitingFile = store.room.appendingPathComponent(waitingID)
        try FileManager.default.createDirectory(at: store.room, withIntermediateDirectories: true)
        try Data("secret-attachment".utf8).write(to: waitingFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: waitingFile.path))

        // Populate FileShelf state, looking URL, and offlineServers.
        store.files.looking = waitingFile
        store.files.copying["kart"] = Task { try? await Task.sleep(for: .seconds(60)) }
        await store.apply(.connection(server: "https://chat.example.org", online: false))
        XCTAssertTrue(store.isOffline)
        store.keep.drafts["kart"] = "draft to wipe"

        let loadedIDs = Set(store.chats.map(\.id))
        XCTAssertFalse(loadedIDs.isEmpty)

        store.clearLocalAccountState(notice: "Removed")
        await store.files.tidying?.value

        XCTAssertFalse(store.isOffline)
        XCTAssertTrue(store.offlineServers.isEmpty)
        XCTAssertNil(store.files.looking)
        XCTAssertTrue(store.files.copying.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: waitingFile.path))
        XCTAssertEqual(Set(notifier.cleared), loadedIDs)
        XCTAssertEqual(store.removalNotice, "Removed")
        XCTAssertFalse(store.devicesLoaded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: windowFile.path))
    }

    func testOpenPairingLinkAcrossAppStates() async {
        let secret = String(repeating: "z", count: 43)
        let link = "https://chat.example.org/pair#\(secret)"

        // 1. Already signed in: calm notice, never falls into joining.
        let signedInSource = Sample.source()
        await signedInSource.configureAccount(username: "sam")
        let signedIn = ChatStore(source: signedInSource)
        await signedIn.load()
        await signedIn.openPairingLink(link)
        XCTAssertNil(signedIn.joining)
        XCTAssertNil(signedIn.arrivalMode)
        XCTAssertFalse(signedIn.pendingPairingSheet)
        XCTAssertEqual(signedIn.accountProblem, "This device is already signed in.")
        XCTAssertEqual(signedIn.problem, "This device is already signed in.")

        // 2. Signed out, new device: switches arrivalMode = .scanQR and completes pairing.
        let newcomerSource = SampleSource()
        let newcomer = ChatStore(source: newcomerSource)
        await newcomer.load()
        XCTAssertTrue(newcomer.isNew)
        await newcomer.openPairingLink(link)
        XCTAssertNil(newcomer.joining)
        XCTAssertTrue(newcomer.isSignedIn)
        XCTAssertNil(newcomer.arrivalMode)

        // 3. Signed out with existing chats: presents pendingPairingSheet and completes pairing.
        let existingSource = Sample.source()
        let existing = ChatStore(source: existingSource)
        await existing.load()
        XCTAssertFalse(existing.isNew)
        await existing.openPairingLink(link)
        XCTAssertNil(existing.joining)
        XCTAssertTrue(existing.isSignedIn)
        XCTAssertFalse(existing.pendingPairingSheet)

        // 4. Cold launch (phase == .loading): queues link until load() completes.
        let coldSource = Sample.source()
        let cold = ChatStore(source: coldSource)
        XCTAssertEqual(cold.phase, .loading)
        await cold.openPairingLink(link)
        XCTAssertFalse(cold.isSignedIn)
        await cold.load()
        XCTAssertTrue(cold.isSignedIn)
        XCTAssertNil(cold.joining)
    }

    func testSignedInZeroChatsIsNewAndSignedIn() async {
        let source = SampleSource()
        await source.configureAccount(username: "sam")
        let store = ChatStore(source: source)
        await store.load()
        XCTAssertTrue(store.isSignedIn)
        XCTAssertTrue(store.isNew)
        XCTAssertEqual(ChatStore.signInTitle(forChatCount: 0), "Sign In")
    }

    func testDeleteAccountClearsStateOnlyOnValidPassword() async {
        let source = Sample.source()
        await source.configureAccount(username: "sam", password: "correct-horse-battery")
        let store = ChatStore(source: source)
        await store.load()
        await store.refreshDevices()
        XCTAssertTrue(store.isSignedIn)
        XCTAssertFalse(store.chats.isEmpty)
        XCTAssertFalse(store.devicesList.isEmpty)

        // Empty password fails without clearing state.
        let emptyOK = await store.deleteAccount(password: "")
        XCTAssertFalse(emptyOK)
        XCTAssertNotNil(store.accountProblem)
        XCTAssertTrue(store.isSignedIn)
        XCTAssertFalse(store.chats.isEmpty)

        // Wrong password fails without clearing state.
        let wrongOK = await store.deleteAccount(password: "wrong")
        XCTAssertFalse(wrongOK)
        XCTAssertNotNil(store.accountProblem)
        XCTAssertTrue(store.isSignedIn)
        XCTAssertFalse(store.chats.isEmpty)

        // Valid password clears account, chats, and devices.
        let deleted = await store.deleteAccount(password: "correct-horse-battery")
        XCTAssertTrue(deleted)
        XCTAssertNil(store.accountProblem)
        XCTAssertFalse(store.isSignedIn)
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertTrue(store.devicesList.isEmpty)
    }

    func testCommandSourceDeleteAccountUsesFromJSON() async throws {
        let runner = RecordingRunner()
        await runner.enqueue(#"{"deleted":true}"#)
        let src = CommandSource(runner: runner)
        try await src.deleteAccount(password: "pw-secret")
        let call = await runner.lastCall()
        XCTAssertEqual(call?.arguments, ["--json", "account", "delete", "--from-json"])
        XCTAssertEqual(call?.input, #"{"password":"pw-secret"}"#)
    }

    func testPasswordVaultAllowsOnlyHostedServer() {
        XCTAssertEqual(PasswordVault.allowedHost(for: "https://hilltop.opentangle.com"), "hilltop.opentangle.com")
        XCTAssertEqual(PasswordVault.allowedHost(for: "https://HILLTOP.OPENTANGLE.COM/"), "hilltop.opentangle.com")
        XCTAssertNil(PasswordVault.allowedHost(for: "https://chat.example.org"))
        XCTAssertNil(PasswordVault.allowedHost(for: "http://127.0.0.1:7460"))
        XCTAssertNil(PasswordVault.allowedHost(for: "http://localhost:7460"))
        XCTAssertNil(PasswordVault.allowedHost(for: ""))
    }

    #if os(macOS)
    func testProcessRunnerTerminatesSubprocessOnCancellation() async throws {
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/sleep"), profileFolder: nil)
        let start = ContinuousClock.now
        let task = Task {
            try await runner.run(["30"], input: nil)
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
        let elapsed = start.duration(to: ContinuousClock.now)
        XCTAssertLessThan(elapsed, .seconds(5))
    }
    #endif
}

private actor BlockingPairingRunner: CommandRunner {
    private(set) var startCount = 0
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilStarted() async {
        if startCount > 0 { return }
        await withCheckedContinuation { startedWaiters.append($0) }
    }

    func run(_ arguments: [String], input: String?) async throws -> Data {
        startCount += 1
        let waiters = startedWaiters
        startedWaiters = []
        for w in waiters { w.resume() }
        try await Task.sleep(for: .seconds(30))
        return Data(#"{"account":{"signed_in":true,"username":"sam"},"added_chats":0,"claimed_chats":0,"merged_chats":0}"#.utf8)
    }

    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> {
        AsyncStream { $0.finish() }
    }
}

@MainActor private final class RecordingNotifier: Notifying {
    private(set) var cleared: [Chat.ID] = []
    func ask() {}
    func show(_ notice: Notice) {}
    func clear(_ chat: Chat.ID) { cleared.append(chat) }
}
