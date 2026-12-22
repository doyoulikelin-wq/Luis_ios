import ImageIO
import SwiftUI
import XCTest
@testable import Guigui

final class CharacterPlaybackTests: XCTestCase {
    private let ids = (1...115).filter { $0 != 104 }.map { String(format: "%02d", $0) }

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

    func testClipWidthReservesWideSpeechBubblesWithoutShrinkingIdlePose() throws {
        let folder = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("GuiguiCharacterAssets/clips")
        let idle = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("01.webp")))
        let bubble = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("86.webp")))
        XCTAssertLessThanOrEqual(idle.centeredWidth, 352)
        // Clip 86 extends to 298 pixels right of center. Both edges need that clearance.
        XCTAssertEqual(bubble.centeredWidth, 596)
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
        for id in ["74", "91"] {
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
    func testRealPlaybackThinkingEndingAnd114DifferentTapClips() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return XCTFail("The test must run in the application host")
        }
        let controller = GuiguiCharacterController()
        let host = UIHostingController(rootView: GuiguiCharacterView(controller: controller))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { controller.frameObserver = nil; window.isHidden = true; window.rootViewController = nil }

        enum Stage { case idle, thinking, closing, taps, lastAction, backToIdle, complete }
        var stage = Stage.idle
        var sawAuthoredEnding = false
        var displayed = Set<String>()
        var lastAction = ""
        var frameTimes: [CFTimeInterval] = []
        let finished = expectation(description: "all 114 actions actually presented")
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
                    stage = .taps
                    Task { @MainActor in controller.performTouch() }
                }
            case .taps where index == 1:
                XCTAssertTrue(displayed.insert(id).inserted, "Repeated before all clips played: \(id)")
                if displayed.count == 114 {
                    lastAction = id
                    frameTimes = [timestamp]
                    stage = .lastAction
                } else {
                    Task { @MainActor in controller.performTouch() }
                }
            case .lastAction where id == lastAction:
                frameTimes.append(timestamp)
                if index == 240 { stage = .backToIdle }
            case .backToIdle where id == "01" && index == 0:
                stage = .complete
                finished.fulfill()
            default: break
            }
        }
        await fulfillment(of: [finished], timeout: 90)
        XCTAssertEqual(displayed, Set(ids))
        let first = try XCTUnwrap(frameTimes.first)
        let last = try XCTUnwrap(frameTimes.last)
        XCTAssertEqual(frameTimes.count, 240)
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
