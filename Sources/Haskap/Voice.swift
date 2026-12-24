import AVFoundation
import HaskapCore
import Speech

/// Turns speech into text on this Mac only. Audio is never saved.
@MainActor final class Voice {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private(set) var heard = ""
    var on: Bool { request != nil }

    static func permit() async -> Bool {
        let s = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        return s ? await AVCaptureDevice.requestAccess(for: .audio) : false
    }
    static var allowed: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    func start(_ update: @escaping @MainActor (String) -> Void) throws {
        guard let r = SFSpeechRecognizer(), r.isAvailable else { throw Stopped("Speech recognition isn't available right now.") }
        guard r.supportsOnDeviceRecognition else { throw Stopped("Your Mac hasn't downloaded speech for this language yet. Turn on Dictation in System Settings, under Keyboard.") }
        stop(); heard = ""
        let q = SFSpeechAudioBufferRecognitionRequest(); q.requiresOnDeviceRecognition = true; q.shouldReportPartialResults = true; q.addsPunctuation = false
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw Stopped("I can't find a microphone.") }
        Self.tap(input, format, q)
        engine.prepare(); try engine.start(); request = q
        task = r.recognitionTask(with: q) { [weak self] result, _ in
            guard let t = result?.bestTranscription.formattedString else { return }
            Task { @MainActor in self?.heard = t; update(t) }
        }
    }
    nonisolated private static func tap(_ n: AVAudioInputNode, _ f: AVAudioFormat, _ q: SFSpeechAudioBufferRecognitionRequest) {
        n.installTap(onBus: 0, bufferSize: 1024, format: f) { b, _ in q.append(b) }
    }
    /// Stops listening and waits briefly for the last words.
    func finish() async -> String {
        guard on else { return "" }
        engine.stop(); engine.inputNode.removeTap(onBus: 0); request?.endAudio()
        var last = heard
        for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(120)); if heard == last, !heard.isEmpty { break }; last = heard }
        task?.cancel(); task = nil; request = nil
        return heard
    }
    func stop() { if on { engine.stop(); engine.inputNode.removeTap(onBus: 0) }; task?.cancel(); task = nil; request = nil }
}
