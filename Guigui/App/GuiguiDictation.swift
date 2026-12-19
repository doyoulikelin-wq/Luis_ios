#if os(iOS)
import AVFoundation
import Combine
@preconcurrency import Speech
import SwiftUI

@MainActor
final class GuiguiDictation: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var isRecording = false
    @Published var needsNetworkConsent = false
    @Published private var session: UUID?
    var isActive: Bool { session != nil }

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var draft: Binding<String>?
    private var original = ""
    private var transcript = ""
    private var observers = Set<AnyCancellable>()

    init() {
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .merge(with: center.publisher(for: AVAudioSession.interruptionNotification).filter {
                ($0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.stop() }
            .store(in: &observers)
    }

    func toggle(draft: Binding<String>) {
        guard !isActive else { stop(); return }
        guard let recognizer else { status = "暂不支持中文听写"; return }
        session = UUID()
        self.draft = draft
        original = draft.wrappedValue
        status = nil
        if recognizer.supportsOnDeviceRecognition {
            authorize(onDevice: true)
        } else {
            needsNetworkConsent = true
        }
    }

    func confirmNetwork() {
        authorize(onDevice: false)
    }

    private func authorize(onDevice: Bool) {
        guard let id = session else { return }
        status = "正在准备听写…"
        Task {
            let permission = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard session == id else { return }
            guard permission == .authorized else {
                finish("请在系统设置中允许癸癸使用语音识别")
                return
            }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard session == id else { return }
            guard granted else {
                finish("请在系统设置中允许癸癸使用麦克风")
                return
            }
            guard let recognizer, recognizer.isAvailable else {
                finish("中文听写暂时不可用，请稍后再试")
                return
            }
            start(recognizer, id: id, onDevice: onDevice || recognizer.supportsOnDeviceRecognition)
        }
    }

    private func start(_ recognizer: SFSpeechRecognizer, id: UUID, onDevice: Bool) {
        let audio = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        self.engine = engine
        do {
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                finish("未检测到可用的麦克风")
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = onDevice
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            isRecording = true
            status = onDevice ? "正在本机听写" : "正在使用 Apple 联网听写"
            recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.session == id else { return }
                    if let text, !text.isEmpty, let draft = self.draft {
                        guard draft.wrappedValue == self.original + self.transcript else {
                            self.finish(nil)
                            return
                        }
                        self.transcript = text
                        draft.wrappedValue = self.original + text
                    }
                    if failed || final {
                        self.finish(self.transcript.isEmpty ? "未识别到语音，请重试" : nil)
                    }
                }
            }
        } catch {
            finish("无法启动麦克风，请检查设备后重试")
        }
    }

    func stop() {
        guard let id = session else { return }
        guard isRecording else {
            if recognition == nil { cancel() }
            return
        }
        endAudio()
        status = "正在整理文字…"
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.session == id else { return }
            self.finish(self.transcript.isEmpty ? "未识别到语音，请重试" : nil)
        }
    }

    func cancel() {
        if let draft, !transcript.isEmpty, draft.wrappedValue == original + transcript {
            draft.wrappedValue = original
        }
        finish(nil)
    }

    func discard() { finish(nil) }

    func dismissStatus() {
        if !isActive { status = nil }
    }

    private func endAudio() {
        guard let engine else { return }
        engine.stop()
        if let request {
            engine.inputNode.removeTap(onBus: 0)
            request.endAudio()
        }
        request = nil
        self.engine = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func finish(_ message: String?) {
        session = nil
        endAudio()
        recognition?.cancel()
        recognition = nil
        needsNetworkConsent = false
        draft = nil
        original = ""
        transcript = ""
        status = message
    }
}
#endif
