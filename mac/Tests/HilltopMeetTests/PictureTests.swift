import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import HilltopMeet

@MainActor final class PictureTests: XCTestCase {
    /// Four colors: red, green, and under them blue, white.
    private func corners(_ width: Int, _ height: Int) -> CGImage {
        let on = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (x, y, color) in [(0, 1, [1, 0, 0, 1]), (1, 1, [0, 1, 0, 1]), (0, 0, [0, 0, 1, 1]), (1, 0, [1, 1, 1, 1])] as [(Int, Int, [CGFloat])] {
            on.setFillColor(CGColor(colorSpace: on.colorSpace!, components: color)!); on.fill(CGRect(x: x * width / 2, y: y * height / 2, width: width / 2, height: height / 2))
        }
        return on.makeImage()!
    }
    /// Red, green and blue at a place from the top left, each on or off.
    private func color(_ image: CGImage, _ x: Int, _ y: Int) -> [Bool] {
        let on = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        on.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let p = on.data!.assumingMemoryBound(to: UInt8.self)
        return [p[0] > 127, p[1] > 127, p[2] > 127]
    }
    private func file(_ image: CGImage, turn: CGImagePropertyOrientation = .up) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, image, [kCGImagePropertyOrientation: turn.rawValue] as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }

    func testThePictureAlwaysFillsTheCircle() {
        var crop = Crop(CGSize(width: 400, height: 200))
        XCTAssertEqual(crop.square, CGRect(x: 100, y: 0, width: 200, height: 200))
        crop.move(9, 9); XCTAssertEqual(crop.square.origin, .zero)
        crop.zoom(to: 2); crop.move(-9, -9); XCTAssertEqual(crop.square, CGRect(x: 300, y: 100, width: 100, height: 100))
        crop.zoom(to: 0.1); XCTAssertEqual(crop.square, CGRect(x: 200, y: 0, width: 200, height: 200))
        crop.zoom(to: 99); XCTAssertEqual(crop.zoom, Crop.closest)
    }

    func testWhatIsInTheCircleIsWhatGoes() async throws {
        let image = corners(400, 200)
        var crop = Crop(CGSize(width: 400, height: 200))
        crop.zoom(to: 2); crop.move(-9, 9)
        let cut = try await ChosenPicture.file(try ChosenPicture.cut(image, crop)).load()
        XCTAssertEqual([cut.width, cut.height], [100, 100])
        XCTAssertEqual(color(cut, 50, 50), [false, true, false], "the top right corner")
        // Lying on its side, as a phone keeps a photo taken upright.
        let upright = try await ChosenPicture.file(file(image, turn: .right)).load()
        XCTAssertEqual([upright.width, upright.height], [200, 400])
        XCTAssertEqual(color(upright, 10, 10), [false, false, true])
        do { _ = try await ChosenPicture.data { Data("words".utf8) }.load(); XCTFail("words aren’t a picture") } catch { XCTAssertEqual((error as? ChatProblem)?.code, "no_picture") }
    }

    func testAPictureAndBack() async throws {
        let source = Sample.source(), store = ChatStore(source: source)
        await store.load()
        let chosen = file(corners(40, 40))
        let problem = await store.setUsualPicture(chosen)
        XCTAssertNil(problem); XCTAssertNotNil(store.profile.picture); XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.path))
        XCTAssertTrue(store.chats.filter(\.isActive).allSatisfy { $0.me?.picture == store.profile.picture })
        _ = await store.setUsualIcon("bird-60")
        XCTAssertNil(store.profile.picture); XCTAssertTrue(store.chats.filter(\.isActive).allSatisfy { $0.me?.picture == nil })
    }

    /// A drawn icon takes a picture off, so nothing may choose one for you.
    func testNoIconIsChosenForSomeoneWithAPicture() async throws {
        let me = Member(seat: "a", name: "Sam", icon: "bird-9", picture: "", kind: .person, mine: true)
        let wren = Member(seat: "a", agent: "Wren", name: "Wren", picture: "", kind: .agent, mine: true)
        let finch = Member(seat: "a", agent: "Finch", name: "Finch", kind: .agent, mine: true)
        let robin = Member(seat: "b", name: "Robin", icon: "bird-9", kind: .person)
        let chat = Chat(id: "kart", title: "Tiny Kart", state: "active", members: [me, wren, finch, robin], unread: 0, pending: 0, head: 1)
        let store = ChatStore(source: SampleSource(name: "Sam", chats: [chat]))
        await store.load()
        try await Task.sleep(for: .milliseconds(200))
        let now = await store.withOwnIcon(store.chats[0])
        XCTAssertEqual(now.me?.picture, ""); XCTAssertEqual(now.me?.icon, "bird-9")
        XCTAssertEqual(now.members.first { $0.name == "Wren" }?.picture, ""); XCTAssertNil(now.members.first { $0.name == "Wren" }?.icon)
        XCTAssertNotNil(now.members.first { $0.name == "Finch" }?.icon)
    }

    func testReturnCreatesAPictureAndPastedLinesStay() {
        for (old, new, words) in [("a red kite", "a red kite\n", "a red kite"), ("a red ki", "a red kite\n", "a red kite"), ("a red kiet", "a red kite\n", "a red kite"), ("a red kite", "a red\n kite", "a red kite"),
                                  ("a red kite", "a red kites", nil), ("", "a red kite\nover a hill", nil), ("a red kite\nover", "a red kite\nover a", nil)] as [(String, String, String?)] {
            XCTAssertEqual(PictureMaker.beforeReturn(old, new), words, new)
        }
    }
}
