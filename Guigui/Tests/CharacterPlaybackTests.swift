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

    private func starCue(_ step: Int, userSelected: Bool = false, moving: Bool = false,
                         thinking: Bool = false, landing: Int = 0, taps: Int = 0,
                         keyboard: Bool = false, reduced: Bool = false) -> StarCue {
        StarCue(step: step, landing: landing, taps: taps, thinking: thinking,
                moving: moving, keyboard: keyboard, reduced: reduced, active: true, userSelected: userSelected)
    }

    func testStarFirstAndSubsequentQuestionsStartThinkingWithoutJumping() {
        var player = StarPlayback()
        let topic = "时辰解读"
        XCTAssertEqual(player.sequence(for: starCue(0, thinking: true), topic: topic), [.thinking])
        XCTAssertEqual(player.sequence(for: starCue(0, landing: 1), topic: topic), [.land, .recording, .idle])
        XCTAssertEqual(player.sequence(for: starCue(1, thinking: true, landing: 1), topic: topic), [.thinking])
    }

    func testStarPagingAndReturningToLatestDoNotReplayTrackSelection() {
        var player = StarPlayback()
        let topic = "堪舆风水"
        XCTAssertEqual(player.sequence(for: starCue(25), topic: topic), [.idle])
        // Drag to the first of 20 visible turns, then use the history buttons.
        let oldestVisible = starCue(6, userSelected: true)
        XCTAssertEqual(player.sequence(for: oldestVisible, topic: topic), [.air, .idle])
        XCTAssertEqual(player.sequence(for: starCue(5), topic: topic), [.idle], "更早的问答")
        XCTAssertEqual(player.sequence(for: starCue(25), topic: topic), [.idle], "回到此刻")
        // The same pair of endpoints should jump on an explicit timeline selection.
        XCTAssertEqual(player.sequence(for: starCue(5, userSelected: true), topic: topic), [.air, .idle])
        XCTAssertEqual(player.sequence(for: starCue(25, userSelected: true), topic: topic), [.air, .idle])
    }

    func testStarFlightDefersReplyButLetsTapOverrideLanding() {
        var player = StarPlayback()
        // The user returns from an older answer to a still-pending question.
        _ = player.sequence(for: starCue(0), topic: "时辰解读")
        let start = starCue(1, userSelected: true, thinking: true)
        let done = starCue(1, landing: 1)
        player.receive(start)
        XCTAssertEqual(player.sequence(for: start, topic: "时辰解读"), [.air, .thinking])
        player.flight = start
        player.receive(starCue(1, userSelected: true))
        XCTAssertEqual(player.taskCue, start)
        player.receive(done)
        XCTAssertEqual(player.taskCue, start)

        var uninterrupted = player
        uninterrupted.flight = nil
        XCTAssertEqual(uninterrupted.taskCue, done)
        XCTAssertEqual(uninterrupted.sequence(for: done, topic: "时辰解读"), [.land, .recording, .idle])

        let tap = starCue(1, landing: 1, taps: 1)
        player.receive(tap)
        XCTAssertEqual(player.taskCue, tap)
        XCTAssertEqual(player.sequence(for: tap, topic: "时辰解读"), [.wave, .idle])
    }

    func testStarScrubAcrossManyTurnsJumpsOnlyOnRelease() {
        var player = StarPlayback()
        let topic = "堪舆风水"
        _ = player.sequence(for: starCue(12), topic: topic)
        for step in stride(from: 11, through: 2, by: -1) {
            let preview = player.sequence(for: starCue(step, moving: true), topic: topic)
            XCTAssertFalse(preview.contains(.air), "Jumped during preview at step \(step)")
        }
        let destination = starCue(2, userSelected: true)
        XCTAssertEqual(player.sequence(for: destination, topic: topic), [.air, .idle])
        XCTAssertFalse(player.sequence(for: destination, topic: topic).contains(.air))
    }

    func testStarHopClearsTheCardAfterItSettlesAndKeepsTheGlintWithTheShoes() throws {
        let folder = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("GuiguiCharacterAssets/clips")
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func visibleRows(_ clip: IndependentWebPFrames, _ index: Int) throws -> ClosedRange<CGFloat> {
            let image = try XCTUnwrap(clip.image(at: index, colorSpace: space))
            let rgba = try XCTUnwrap(image.dataProvider?.data) as Data
            func visible(_ row: Int) -> Bool {
                let start = row * image.bytesPerRow
                return stride(from: start + 3, to: start + image.width * 4, by: 4).contains { rgba[$0] > 16 }
            }
            let rows = 0..<image.height
            let head = try XCTUnwrap(rows.first(where: visible))
            let shoe = try XCTUnwrap(rows.last(where: visible))
            return CGFloat(head)...CGFloat(shoe)
        }

        let idle = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("01.webp")))
        let air = try XCTUnwrap(IndependentWebPFrames(url: folder.appendingPathComponent("110.webp")))
        let ground = try visibleRows(idle, 0).upperBound + StarHop(progress: 0).imageY
        let (indices, period) = GuiguiAction.air.samples(right: false, reduced: false)
        let scale: CGFloat = 64 / 384
        var lifts: [CGFloat] = []
        for (tick, index) in indices.enumerated() {
            let hop = StarHop(progress: CGFloat(tick) / CGFloat(indices.count - 1))
            let rows = try visibleRows(air, index)
            let lift = (ground - rows.upperBound - hop.imageY) * scale
            XCTAssertGreaterThan((rows.lowerBound + hop.imageY) * scale, 2, "Hair at frame \(index)")
            XCTAssertEqual(lift, hop.arcLift * scale, accuracy: 1, "Glint at frame \(index)")
            lifts.append(lift)
        }
        let peak = try XCTUnwrap(lifts.indices.max { lifts[$0] < lifts[$1] })
        XCTAssertGreaterThanOrEqual(StarHop.preparation + period * peak, .milliseconds(320))
        XCTAssertGreaterThan(lifts[peak], 9)
        XCTAssertEqual(try XCTUnwrap(lifts.first), 0, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(lifts.last), 0, accuracy: 1)
    }

    func testStarScrubBackToOriginalTurnDoesNotJump() {
        var player = StarPlayback()
        _ = player.sequence(for: starCue(3), topic: "时辰解读")
        for step in [4, 8, 6, 4] {
            _ = player.sequence(for: starCue(step, moving: true), topic: "堪舆风水")
        }
        XCTAssertEqual(player.sequence(for: starCue(3), topic: "时辰解读"), [.idle])
    }

    func testStarKeyboardOrReducedMotionInterruptsFlightWithoutReplayingIt() {
        let topic = "时辰解读"
        for interruption in [starCue(4, userSelected: true, keyboard: true),
                             starCue(4, userSelected: true, reduced: true)] {
            var player = StarPlayback()
            _ = player.sequence(for: starCue(3), topic: topic)
            let destination = starCue(4, userSelected: true)
            player.receive(destination)
            XCTAssertTrue(player.sequence(for: destination, topic: topic).contains(.air))
            player.flight = destination

            player.receive(interruption)
            XCTAssertEqual(player.taskCue, interruption)
            XCTAssertFalse(player.sequence(for: interruption, topic: topic).contains(.air))
            // Selecting a turn while motion is suppressed must not queue a later jump.
            let next = starCue(5, userSelected: true, keyboard: interruption.keyboard, reduced: interruption.reduced)
            player.receive(next)
            XCTAssertFalse(player.sequence(for: next, topic: topic).contains(.air))
            let resumed = starCue(5, userSelected: true)
            player.receive(resumed)
            XCTAssertEqual(player.sequence(for: resumed, topic: topic), [.idle])
            XCTAssertTrue(player.sequence(for: starCue(6, userSelected: true), topic: topic).contains(.air))
        }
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

    func testFanOpensWithoutBlackFramesOrChangesToNeighboringClips() async throws {
        let folder = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("GuiguiCharacterAssets/clips")
        let decoder = FrameDecoder()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var reds: [Double] = []
        for id in ["15", "74"] {
            let url = folder.appendingPathComponent("\(id).webp")
            let original = try XCTUnwrap(IndependentWebPFrames(url: url))
            for index in 14...17 {
                let decoded = await decoder.image(url, at: index)
                let frame = try XCTUnwrap(decoded)
                let pixels = try XCTUnwrap(frame.dataProvider?.data) as Data
                if id != "15" || index == 14 || index == 17 {
                    let raw = try XCTUnwrap(original.image(at: index, colorSpace: space))
                    XCTAssertEqual(pixels, try XCTUnwrap(raw.dataProvider?.data) as Data)
                }
                if id == "15" {
                    // Opaque hair turning into pale paper inside the original black patch.
                    let offset = 244 * frame.bytesPerRow + 244 * 4
                    reds.append(Double(pixels[offset]))
                    XCTAssertGreaterThanOrEqual(pixels[offset + 3], 254)
                }
            }
        }
        let step = (reds[3] - reds[0]) / 3
        XCTAssertGreaterThan(step, 30)
        XCTAssertEqual(reds[1], reds[0] + step, accuracy: 3)
        XCTAssertEqual(reds[2], reds[3] - step, accuracy: 3)
    }

    @MainActor
    func testSmallReplyCharacterUsesTheWholeButtonWithoutInterceptingOutsideTaps() {
        let surface = CharacterSurface(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        XCTAssertTrue(surface.point(inside: CGPoint(x: 3, y: 3), with: nil))
        XCTAssertFalse(surface.point(inside: CGPoint(x: 45, y: 22), with: nil))
        surface.bounds.size = CGSize(width: 352, height: 384)
        XCTAssertFalse(surface.point(inside: CGPoint(x: 3, y: 3), with: nil))
    }

    #if DEBUG
    @MainActor
    func testDailyFanFinishesAndOnlyOwnsAutomaticPlayback() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let controller = GuiguiCharacterController()
        controller.hapticsEnabled = false
        XCTAssertFalse(controller.startDailyFan(), "Offscreen characters cannot start an automatic clip")
        let window = UIWindow(windowScene: scene)
        defer { controller.frameObserver = nil; window.isHidden = true; window.rootViewController = nil }
        let ready = expectation(description: "visible idle character")
        controller.frameObserver = { [weak controller] id, _, _ in
            guard id == "01" else { return }
            controller?.frameObserver = nil
            ready.fulfill()
        }
        window.rootViewController = UIHostingController(rootView: GuiguiCharacterView(controller: controller))
        window.isHidden = false
        await fulfillment(of: [ready], timeout: 5)
        if UIAccessibility.isReduceMotionEnabled {
            XCTAssertFalse(controller.startDailyFan())
            return
        }

        let url = try XCTUnwrap(GuiguiActionPack.shared.clipURL("113"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let lastRecordingFrame = CGImageSourceGetCount(source) - 1
        let finished = expectation(description: "recording finishes, then one automatic fan returns to idle")
        var completedRecording = false
        var sawFan = false
        controller.frameObserver = { [weak controller] id, index, _ in
            guard let controller else { return }
            if id == "113", index == lastRecordingFrame {
                XCTAssertFalse(controller.isDailyFanning)
                completedRecording = true
            } else if id == "15", index == 0 {
                XCTAssertTrue(completedRecording, "Entering a new chat must not cut off the previous action")
                XCTAssertFalse(sawFan, "The automatic fan must not loop")
                XCTAssertTrue(controller.isDailyFanning)
                sawFan = true
            } else if sawFan, id == "01" {
                XCTAssertFalse(controller.isDailyFanning)
                controller.frameObserver = nil
                finished.fulfill()
            }
        }
        controller.perform(.recording)
        XCTAssertTrue(controller.startDailyFan(), "A new visit can wait for the previous answer's reaction")
        XCTAssertFalse(controller.isDailyFanning, "Leaves must not start while the fan is pending")
        XCTAssertFalse(controller.startDailyFan())
        await fulfillment(of: [finished], timeout: 35)

        XCTAssertTrue(controller.startDailyFan())
        XCTAssertFalse(controller.startDailyFan())
        controller.stopDailyFan()
        XCTAssertFalse(controller.isDailyFanning)
        XCTAssertTrue(controller.startDailyFan())
        controller.setThinking(true)
        XCTAssertFalse(controller.isDailyFanning)
        controller.stopDailyFan()
        XCTAssertFalse(controller.startDailyFan())
        controller.setThinking(false)

        XCTAssertTrue(controller.startDailyFan())
        controller.perform(.fan)
        XCTAssertFalse(controller.isDailyFanning)
        controller.stopDailyFan()
        XCTAssertTrue(controller.startDailyFan())
        XCTAssertFalse(controller.isDailyFanning, "An explicit reaction can use the very same clip")
        controller.stopDailyFan()
        XCTAssertTrue(controller.startDailyFan(), "Opening the book cancels the pending request")
        XCTAssertFalse(controller.isDailyFanning, "Cancelling the request must preserve the reaction")

        // Cancel thinking before its first frame to return to idle without a closing animation.
        controller.setThinking(true)
        controller.setThinking(false)
        XCTAssertTrue(controller.startDailyFan(), "Thinking must have cleared the previous pending request")
        XCTAssertTrue(controller.isDailyFanning)
        controller.tapCharacter()
        XCTAssertFalse(controller.isDailyFanning)
        controller.stopDailyFan()
        XCTAssertTrue(controller.startDailyFan())
        XCTAssertFalse(controller.isDailyFanning, "A late overlay stop must not cancel the user's tap")
        controller.tapCharacter()
        XCTAssertTrue(controller.startDailyFan(), "A new tap cancels pending playback even before its first frame")
        XCTAssertFalse(controller.isDailyFanning)
        controller.stopDailyFan()
    }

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
