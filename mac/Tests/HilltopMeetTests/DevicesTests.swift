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

    func testCreateAccountWithOptionalEmailAndSignOut() async {
        let source = Sample.source()
        let store = ChatStore(source: source)
        await store.load()
        XCTAssertEqual(store.signInButtonTitle, "Sign In and Add 7 Chats")

        let outcome = await store.createAccount(username: "sam", password: PasswordGenerator.generate(), email: "sam@example.org")
        XCTAssertEqual(outcome, .verifyEmail("sam@example.org"))
        XCTAssertTrue(store.isSignedIn)

        let confirmed = await store.confirmEmail("sam@example.org", code: "123456")
        XCTAssertTrue(confirmed)
        XCTAssertEqual(store.emailStatus?.email, "sam@example.org")

        let out = await store.signOut()
        XCTAssertEqual(out?.signedOut, true)
        XCTAssertFalse(store.isSignedIn)
        XCTAssertTrue(store.isNew)
        XCTAssertNil(store.removalNotice)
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
}
