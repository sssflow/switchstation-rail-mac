import AVFoundation

/// P1-NOT-10: speaks short phrases with the system voice (System Settings › Spoken Content).
/// On-device, no permission, no network. Phrases are never logged.
@MainActor
final class SpeechAnnouncer: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    /// Phrases queued but not started yet; an identical phrase already waiting is dropped.
    private var waiting: [String] = []

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        guard !text.isEmpty, !waiting.contains(text) else { return }
        waiting.append(text)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    /// Settings › Play: speak now, whatever the Voice switch says.
    func preview(_ text: String) {
        stop()
        speak(text)
    }

    /// 🔊 off: stop mid-sentence and drop the queue.
    func stop() {
        waiting.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in self.started(text) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in self.started(text) }
    }

    private func started(_ text: String) {
        if let index = waiting.firstIndex(of: text) { waiting.remove(at: index) }
    }
}
