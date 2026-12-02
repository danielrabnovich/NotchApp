import AVFoundation
import Observation
import Speech

/// Speech to text on this iPhone only (on-device recognition): what's said never leaves the phone.
@MainActor @Observable
final class Dictation {
    private(set) var text = ""
    private(set) var listening = false
    private(set) var problem: String?

    private let engine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    /// Text from earlier stretches: recognition restarts after pauses, so each stretch is kept.
    private var before = ""

    func start() async {
        problem = nil
        guard await Self.authorized() else {
            problem = "NotchApp needs Speech Recognition and the microphone: Settings › Apps › NotchApp."
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            problem = "Dictation on this iPhone isn't available for its language. You can type instead."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            nonisolated(unsafe) let feed = request
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                feed.append(buffer)
            }
            engine.prepare()
            try engine.start()
        } catch {
            problem = "The microphone didn't start: \(error.localizedDescription)"
            return
        }
        before = text.isEmpty ? "" : text + " "
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self else { return }
                if let words { self.text = self.before + words }
                if finished && self.listening { self.stop() }
            }
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        task?.finish()
        task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func edit(_ text: String) { self.text = text }

    private static func authorized() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}
