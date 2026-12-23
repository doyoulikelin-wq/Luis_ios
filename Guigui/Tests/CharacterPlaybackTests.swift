import ImageIO
import SwiftUI
import XCTest
@testable import Guigui

final class CharacterPlaybackTests: XCTestCase {
    private let ids = (1...115).filter { $0 != 104 }.map { String(format: "%02d", $0) }
    private let bundled = ["01", "03", "04", "15", "44", "48", "74", "76", "110", "113"]

    func testBundledClipsKeepFullCatalog() throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("GuiguiCharacterAssets")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("clips").path)
        XCTAssertEqual(Set(files.filter { $0.hasSuffix(".webp") }), Set(bundled.map { "\($0).webp" }))
        let catalog = GuiguiActionCatalog.bundled()
        XCTAssertEqual(catalog.actions.map(\.id).sorted(), ids.sorted())
        XCTAssertEqual(Set(catalog.actions.filter { $0.sha256 == nil }.map(\.id)), Set(bundled))
        XCTAssertEqual(catalog.actions.filter { $0.sha256?.count == 64 && ($0.size ?? 0) > 0 }.count, 104)
    }

    func testTouchDeckUsesAll114BeforeRepeating() {
        var deck = GuiguiTouchDeck(ids: ids)
        var previous: String?
        for _ in 0..<3 {
            var cycle = Set<String>()
            for _ in ids {
                guard let id = deck.reserve(excluding: []) else { return XCTFail("Empty touch deck") }
                XCTAssertNotEqual(id, previous)
                XCTAssertEqual(deck.reserve(excluding: []), id, "An unplayed choice must remain reserved")
                XCTAssertTrue(cycle.insert(id).inserted)
                deck.displayed(id)
                previous = id
            }
            XCTAssertEqual(cycle, Set(ids))
        }
    }

    func testUnavailableAnimationIsSkipped() {
        var deck = GuiguiTouchDeck(ids: ["01", "93"])
        XCTAssertEqual(deck.reserve(excluding: ["01"]), "93")
        deck.displayed("93")
        XCTAssertEqual(deck.reserve(excluding: ["01"]), "93")
        XCTAssertNil(deck.reserve(excluding: ["01", "93"]))
    }

    func testTouchDeckChangesWithPackEvenWithAReservedClip() throws {
        var deck = GuiguiTouchDeck(ids: bundled)
        let first = try XCTUnwrap(deck.reserve(excluding: []))
        deck.displayed(first)
        XCTAssertTrue(deck.update(ids: ids))
        let optional = try XCTUnwrap(deck.reserve(excluding: Set(bundled)))
        XCTAssertFalse(bundled.contains(optional))
        XCTAssertFalse(deck.update(ids: ids))
        XCTAssertEqual(deck.reserve(excluding: []), optional)
        XCTAssertTrue(deck.update(ids: bundled))
        var played = Set<String>()
        for _ in bundled {
            let id = try XCTUnwrap(deck.reserve(excluding: []))
            if played.isEmpty { XCTAssertNotEqual(id, first) }
            played.insert(id)
            deck.displayed(id)
        }
        XCTAssertEqual(played, Set(bundled))
    }

    func testStarKnockFallbackUsesWaveFrames() throws {
        var player = StarPlayback()
        func cue(_ landing: Int) -> StarCue {
            StarCue(step: 0, landing: landing, taps: 0, thinking: false,
                    moving: false, keyboard: false, reduced: false, active: true)
        }
        _ = player.sequence(for: cue(0), topic: "人际往来")
        let actions = player.sequence(for: cue(1), topic: "人际往来")
        XCTAssertEqual(actions.map { $0.resolved(packInstalled: true) }, [.land, .knock, .idle])
        let offline = actions.map { $0.resolved(packInstalled: false) }
        XCTAssertEqual(offline, [.land, .wave, .idle])
        let wave = try XCTUnwrap(offline.first(where: { $0 == .wave }))
        XCTAssertEqual(wave.samples(right: false, reduced: false).indices, Array(12...118))
        XCTAssertEqual(wave.samples(right: false, reduced: true).indices, [65])
    }

    func testStarFlightDefersReplyButLetsTapOverrideLanding() {
        func cue(thinking: Bool = false, landing: Int = 0, taps: Int = 0) -> StarCue {
            StarCue(step: 0, landing: landing, taps: taps, thinking: thinking,
                    moving: false, keyboard: false, reduced: false, active: true)
        }
        var player = StarPlayback()
        let start = cue(thinking: true), done = cue(landing: 1)
        player.receive(start)
        XCTAssertEqual(player.sequence(for: start, topic: "时辰解读"), [.air, .thinking])
        player.flight = start
        player.receive(cue())
        XCTAssertEqual(player.taskCue, start)
        player.receive(done)
        XCTAssertEqual(player.taskCue, start)

        var uninterrupted = player
        uninterrupted.flight = nil
        XCTAssertEqual(uninterrupted.taskCue, done)
        XCTAssertEqual(uninterrupted.sequence(for: done, topic: "时辰解读"), [.land, .recording, .idle])

        let tap = cue(landing: 1, taps: 1)
        player.receive(tap)
        XCTAssertEqual(player.taskCue, tap)
        XCTAssertEqual(player.sequence(for: tap, topic: "时辰解读"), [.wave, .idle])
    }

    func testClipWidthReservesWideActionsWithoutShrinkingIdlePose() throws {
        let folder = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("GuiguiCharacterAssets/clips")
        let idle = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("01.webp")))
        let run = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("44.webp")))
        XCTAssertLessThanOrEqual(idle.centeredWidth, 352)
        XCTAssertEqual(run.centeredWidth, 416)
    }

    func testIndependentFramesMatchOriginalCompositedPixels() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func pixels(_ image: CGImage) throws -> Data {
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Data(bytes: try XCTUnwrap(bitmap.data), count: bitmap.bytesPerRow * bitmap.height)
        }
        let main = try XCTUnwrap(Bundle.main.resourceURL)
        for id in ["74", "44"] {
            let url = main.appendingPathComponent("GuiguiCharacterAssets/clips/\(id).webp")
            let frames = try XCTUnwrap(IndependentWebPFrames(url: url))
            let original = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(frames.count, CGImageSourceGetCount(original))
            for index in [0, 49, 155, 227, 239] {
                let frame = try XCTUnwrap(frames.image(at: index, colorSpace: space))
                let expected = try XCTUnwrap(CGImageSourceCreateImageAtIndex(original, index, nil))
                XCTAssertEqual(try pixels(frame), try pixels(expected), "Clip \(id), frame \(index)")
            }
        }
    }

    #if DEBUG
    @MainActor
    func testRealPlaybackThinkingEndingAndAvailableTapClips() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return XCTFail("The test must run in the application host")
        }
        let pack = GuiguiActionPack.shared
        let expected = Set(pack.isInstalled ? ids : bundled)
        XCTAssertEqual(Set(pack.availableIDs), expected)
        let knock = pack.isInstalled ? "45" : "04"
        let controller = GuiguiCharacterController()
        let host = UIHostingController(rootView: GuiguiCharacterView(controller: controller))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { controller.frameObserver = nil; window.isHidden = true; window.rootViewController = nil }

        enum Stage { case idle, thinking, closing, reaction, taps, lastAction, backToIdle, complete }
        var stage = Stage.idle
        var sawAuthoredEnding = false
        var displayed = Set<String>()
        var lastAction = ""
        var lastIndex = 0
        var frameTimes: [CFTimeInterval] = []
        let finished = expectation(description: "all \(expected.count) available actions actually presented")
        controller.frameObserver = { [weak controller] id, index, timestamp in
            guard let controller else { return }
            switch stage {
            case .idle where id == "01" && index >= 1:
                stage = .thinking
                Task { @MainActor in controller.setThinking(true) }
            case .thinking where id == "74" && index >= 3:
                stage = .closing
                Task { @MainActor in controller.setThinking(false); controller.perform(.recording) }
            case .closing:
                if id == "74", index >= 227 { sawAuthoredEnding = true }
                if id == "113", index == 1 {
                    XCTAssertTrue(sawAuthoredEnding)
                    stage = .reaction
                    Task { @MainActor in controller.perform(.knock) }
                }
            case .reaction where index == 1:
                XCTAssertEqual(id, knock)
                stage = .taps
                Task { @MainActor in controller.performTouch() }
            case .taps where index == 1:
                XCTAssertTrue(displayed.insert(id).inserted, "Repeated before all clips played: \(id)")
                if displayed.count == expected.count {
                    // The full pack also has short actions (118 or 123 frames).
                    guard let url = pack.clipURL(id),
                          let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                        XCTFail("Missing WebP for the last action")
                        finished.fulfill()
                        return
                    }
                    lastIndex = CGImageSourceGetCount(source) - 1
                    lastAction = id
                    frameTimes = [timestamp]
                    stage = .lastAction
                } else {
                    Task { @MainActor in controller.performTouch() }
                }
            case .lastAction where id == lastAction:
                frameTimes.append(timestamp)
                if index == lastIndex { stage = .backToIdle }
            case .backToIdle where id == "01" && index == 0:
                stage = .complete
                finished.fulfill()
            default: break
            }
        }
        await fulfillment(of: [finished], timeout: 90)
        XCTAssertEqual(displayed, expected)
        let first = try XCTUnwrap(frameTimes.first)
        let last = try XCTUnwrap(frameTimes.last)
        XCTAssertEqual(frameTimes.count, lastIndex)
        XCTAssertLessThan(last - first, 12, "A 24 fps action must return on time")
        let intervals = zip(frameTimes, frameTimes.dropFirst()).map { $1 - $0 }.sorted()
        if !intervals.isEmpty {
            let timing = XCTAttachment(string: String(format: "id=%@ frames=%d duration=%.3fs p95=%.1fms max=%.1fms",
                lastAction, frameTimes.count, last - first, intervals[intervals.count * 95 / 100] * 1000,
                intervals[intervals.count - 1] * 1000))
            timing.name = "Rendered frame timing"
            timing.lifetime = .keepAlways
            add(timing)
        }
    }
    #endif
}
