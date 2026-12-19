#if DEBUG
import AVFAudio
import Combine
import Foundation

@MainActor
final class GuiguiDemoVoice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var speaking = false
    @Published private(set) var spoken = ""

    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var onset: TimeInterval = 0
    private var syllables = 0

    // Sample one opening per character between real word boundaries.
    var mouth: CGFloat {
        guard speaking, syllables > 0 else { return 0 }
        let phase = (ProcessInfo.processInfo.systemUptime - onset) / 0.19
        guard phase >= 0, phase < Double(syllables) else { return 0 }
        return CGFloat(sin(.pi * (phase - floor(phase))))
    }

    func speak(_ text: String) {
        stop()
        spoken = ""
        guard !text.isEmpty, let voice = AVSpeechSynthesisVoice(language: "zh-CN") else {
            spoken = text
            return
        }
        let line = AVSpeechUtterance(string: text)
        line.voice = voice
        current = line
        speaking = true
        // Dictation leaves the shared audio session in record-only mode.
        synthesizer.usesApplicationAudioSession = false
        synthesizer.delegate = self
        synthesizer.speak(line)
        // A simulator can list a voice even when the speech service cannot start.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, current === line, spoken.isEmpty else { return }
            stop()
            spoken = text
        }
    }

    func stop() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        speaking = false
        syllables = 0
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                      willSpeakRangeOfSpeechString range: NSRange,
                                      utterance: AVSpeechUtterance) {
        let time = ProcessInfo.processInfo.systemUptime
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let line = current, ObjectIdentifier(line) == id else { return }
            let text = line.speechString
            guard let word = Range(range, in: text) else { return }
            onset = time
            syllables = text[word].filter { $0.isLetter || $0.isNumber }.count
            spoken = String(text[..<word.upperBound])
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                      didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let line = current, ObjectIdentifier(line) == id else { return }
            spoken = line.speechString
            current = nil
            speaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                      didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let line = current, ObjectIdentifier(line) == id else { return }
            current = nil
            speaking = false
        }
    }
}
#endif
