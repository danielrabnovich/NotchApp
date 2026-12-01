import AVFoundation
import NotchKit
import AppKit

/// Guide's replies, read aloud on this Mac a sentence at a time while the rest is still being
/// written, with the best voice installed for your language. Nothing leaves the Mac for this.
/// Each sentence says when it starts, so the pointer moves as the voice gets to that part.
@MainActor
final class GuideVoice: NSObject {
    static let shared = GuideVoice()

    enum Mode: String, CaseIterable, Identifiable {
        case spoken, text
        var id: String { rawValue }
        var title: String { self == .spoken ? "Out loud" : "Text only" }
    }

    private let synthesizer = AVSpeechSynthesizer()
    /// What each queued utterance does when the voice gets to it, with the utterance itself held
    /// (and compared): a stopped one's late "cancelled" must not take the next one's start with it,
    /// which matching by address alone did once its memory was reused (the pointer then never moved).
    private var starts: [ObjectIdentifier: (utterance: AVSpeechUtterance, run: @MainActor () -> Void)] = [:]
    private var pending = 0
    /// Called when everything queued has been said.
    var onIdle: (@MainActor () -> Void)?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { pending > 0 }

    /// Says `text` after whatever is queued; `onStart` runs as it begins (straight away with no voice).
    func say(_ text: String, onStart: @escaping @MainActor () -> Void) {
        let spoken = GuideReply.speakable(text)
        guard AppSettings.shared.guideVoice == .spoken, !spoken.isEmpty else { onStart(); return }
        let utterance = AVSpeechUtterance(string: spoken)
        utterance.voice = Self.bestVoice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        utterance.postUtteranceDelay = 0.05
        let first = pending == 0
        starts[ObjectIdentifier(utterance)] = (utterance, onStart)
        pending += 1
        synthesizer.speak(utterance)
        // Should the voice never say it's started (a stalled audio device), the pointer still goes.
        if first {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, let entry = self.starts[ObjectIdentifier(utterance)], entry.utterance === utterance else { return }
                self.starts.removeValue(forKey: ObjectIdentifier(utterance))
                entry.run()
            }
        }
    }

    /// Runs (or drops) the start of exactly this utterance.
    private func started(_ utterance: AVSpeechUtterance, run: Bool) {
        let id = ObjectIdentifier(utterance)
        guard let entry = starts[id], entry.utterance === utterance else { return }
        starts.removeValue(forKey: id)
        if run { entry.run() }
    }

    /// Stops talking and drops what's queued.
    func stop() {
        starts.removeAll()
        pending = 0
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Says a test line (Settings' "Try It").
    func test() {
        stop()
        say("Hi, I'm Guide. Hold the key, ask me anything about your screen, and I'll show you where things are.") {}
    }

    /// The highest-quality voice installed for the Mac's language (Premium, then Enhanced), else the
    /// system's own. Better voices are a free download in System Settings › Accessibility › Spoken Content.
    private static var bestVoice: AVSpeechSynthesisVoice? {
        if let cached { return cached.voice }
        let language = Locale.current.language
        let code = language.languageCode?.identifier ?? "en"
        let region = language.region?.identifier
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code) && !$0.voiceTraits.contains(.isNoveltyVoice) }
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            let quality = switch v.quality { case .premium: 20; case .enhanced: 10; default: 0 }
            return quality + (region.map { v.language.hasSuffix($0) } == true ? 1 : 0)
        }
        let best = voices.max(by: { score($0) < score($1) }).flatMap { $0.quality == .default ? nil : $0 }
        cached = (best, Date())
        return best
    }

    /// Looked up once a launch (a voice downloaded meanwhile is picked up next time).
    private static var cached: (voice: AVSpeechSynthesisVoice?, at: Date)?

    private func finishedOne() {
        pending = max(0, pending - 1)
        if !isSpeaking { onIdle?() }
    }
}

extension GuideVoice: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.started(utterance, run: true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishedOne() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.started(utterance, run: false) }
    }
}
