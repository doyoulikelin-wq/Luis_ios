import Foundation
import Observation

/// Owns the displayed frame. A computed future frame is never shown while paused.
@MainActor @Observable final class FlowStore {
    private(set) var input: BirthInput?
    private(set) var layerProjection = OrbitGeometry.Projection.reference
    private(set) var natal: [Double] = []
    private(set) var flow: [Double] = []
    private(set) var frame: OrbitFrame?
    private(set) var frameID = 0
    private(set) var isLoading = false
    private(set) var isSeeking = false
    private(set) var seekTargetMs: Double?
    private(set) var isPlaying = false
    private(set) var speed: EvolutionSpeed = .month
    private(set) var observationZone = TimeZone.current
    private(set) var errorMessage: String?

    private var resumeWhenReady = false
    private var engine = OrbitEngine()
    private var generation = 0
    private var sessionStarted = false
    private var buffered: OrbitFrame?
    private var generationTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    var progress: Double {
        guard let frame, frame.nowMs > frame.birthMs else { return 0 }
        return min(1, max(0, (frame.epochMs - frame.birthMs) / (frame.nowMs - frame.birthMs)))
    }

    var reachedPresent: Bool { frame.map { $0.epochMs >= $0.nowMs } ?? false }

    func load(_ profile: GuiguiProfile, playWhenReady: Bool = true,
              at epochMs: Double? = nil, zone: TimeZone = .current) {
        observationZone = zone
        prepare(targetEpochMs: epochMs, retainNatal: false, playWhenReady: playWhenReady) {
            try await Task.detached(priority: .userInitiated) {
                try CalendarEngine.orbitInput(profile, observationZone: zone)
            }.value
        }
    }

    func stop() {
        invalidate()
        resumeWhenReady = false
        isLoading = false
        isSeeking = false
        seekTargetMs = nil
        errorMessage = nil
        clearFrame()
    }

    private func invalidate() {
        generation += 1
        isPlaying = false
        playTask?.cancel()
        generationTask?.cancel()
        playTask = nil
        generationTask = nil
        buffered = nil
        sessionStarted = false
        engine.invalidate()
    }

    private func clearFrame() {
        input = nil
        frame = nil
        natal = []
        flow = []
        frameID += 1
    }

    func setSpeed(_ value: EvolutionSpeed) {
        // An already computed packet is kept: discarding it would skip history.
        speed = value
    }

    func seekNow() {
        guard let input else { return }
        let now = (Date().timeIntervalSince1970 * 1_000).rounded(.down)
        prepare(targetEpochMs: now, retainNatal: true, playWhenReady: false) { input }
    }

    func seek(to epochMs: Double) {
        guard let input, let displayed = frame, epochMs.isFinite else { return }
        let now = (Date().timeIntervalSince1970 * 1_000).rounded(.down)
        let target = min(now, max(displayed.birthMs, epochMs.rounded()))
        prepare(targetEpochMs: target, retainNatal: true, playWhenReady: false) { input }
    }

    private func prepare(targetEpochMs: Double?, retainNatal: Bool, playWhenReady: Bool,
                         input resolve: @escaping @MainActor () async throws -> BirthInput) {
        invalidate()
        let request = generation
        engine = OrbitEngine()
        let currentEngine = engine
        isLoading = true
        isSeeking = retainNatal
        seekTargetMs = targetEpochMs
        errorMessage = nil
        resumeWhenReady = playWhenReady
        if !retainNatal { clearFrame() }
        generationTask = Task { [weak self] in
            do {
                let birth = try await resolve()
                try Task.checkCancellation()
                let result = try await currentEngine.generate(birth, at: targetEpochMs)
                guard let self, request == self.generation, !Task.isCancelled else { return }
                self.input = birth
                self.accept(result)
                self.isLoading = false
                self.isSeeking = false
                self.seekTargetMs = nil
                if self.resumeWhenReady { self.play() }
            } catch {
                guard let self, request == self.generation, !Task.isCancelled else { return }
                self.isLoading = false
                self.isSeeking = false
                self.seekTargetMs = nil
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard let input, !isLoading, frame != nil, errorMessage == nil else { return }
        if reachedPresent {
            prepare(targetEpochMs: nil, retainNatal: true, playWhenReady: true) { input }
            return
        }
        isPlaying = true
        guard playTask == nil else { return }
        let request = generation
        let currentEngine = engine
        playTask = Task { [weak self] in
            guard let self else { return }
            defer { if request == self.generation { self.playTask = nil } }
            do {
                if !self.sessionStarted {
                    let first = try await currentEngine.startContinuous()
                    guard request == self.generation, !Task.isCancelled else { return }
                    self.sessionStarted = true
                    if self.isPlaying { self.accept(first) } else { self.buffered = first }
                }
                while self.isPlaying, request == self.generation, !Task.isCancelled {
                    let began = ContinuousClock.now
                    let next: OrbitFrame
                    if let prefetched = self.buffered {
                        next = prefetched
                    } else {
                        guard let displayed = self.frame else { return }
                        let remaining = displayed.nowMs - displayed.epochMs
                        guard remaining > 0 else { self.pause(); return }
                        let duration = self.speed.civilMillisecondsPerFrame(at: displayed.epochMs, in: self.observationZone)
                        next = try await currentEngine.advance(civilMilliseconds: min(duration, remaining))
                    }
                    guard request == self.generation, !Task.isCancelled else { return }
                    self.buffered = next
                    let elapsed = began.duration(to: .now)
                    if elapsed < .milliseconds(40) {
                        try await Task.sleep(for: .milliseconds(40) - elapsed)
                    }
                    guard request == self.generation, !Task.isCancelled else { return }
                    guard self.isPlaying else { return }
                    self.buffered = nil
                    self.accept(next)
                    if self.reachedPresent { self.pause() }
                }
            } catch {
                guard request == self.generation, !Task.isCancelled else { return }
                self.isPlaying = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func pause() {
        resumeWhenReady = false
        // Let an in-flight calculation finish into `buffered`; do not change the screen.
        isPlaying = false
    }

    private func accept(_ next: OrbitFrame) {
        if natal.isEmpty, let seed = next.natal {
            natal = seed
            layerProjection = OrbitGeometry.sharedProjection(natal: seed, flow: [])
        }
        flow = next.flow
        frame = next
        frameID += 1
    }
}
