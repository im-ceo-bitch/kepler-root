import Foundation
import AVFoundation
import Speech
import Combine

/// Live microphone buffers only. Never uses a recording file or a network fallback.
@MainActor final class PassSpeech: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var pending = false
    @Published private(set) var transcript = ""
    @Published private(set) var error: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var generation = UUID()
    private var tapInstalled = false
    private var prior: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var timeout: Task<Void, Never>?
    func start(locale: String) async {
        guard !listening, !pending else { return }
        cancel(); error = nil; pending = true
        let token = generation
        defer { if generation == token { pending = false } }
        guard let speech = SFSpeechRecognizer(locale: Locale(identifier: locale)), speech.supportsOnDeviceRecognition else {
            error = sidText("Локальная модель этого языка недоступна. Используйте клавиатуру.", "Offline speech for this language is unavailable. Use the keyboard."); return
        }
        let permitted = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard generation == token, !Task.isCancelled else { return }
        guard permitted else { error = sidText("Доступ к распознаванию не предоставлен.", "Speech permission denied."); return }
        let mic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }
        guard generation == token, !Task.isCancelled else { return }
        guard mic, speech.supportsOnDeviceRecognition, speech.isAvailable else { error = sidText("Микрофон или офлайн-модель недоступны.", "Microphone or offline model unavailable."); return }
        do {
            let session = AVAudioSession.sharedInstance()
            prior = (session.category, session.mode, session.categoryOptions)
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw SpyderIDFailure.storage }
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true; req.shouldReportPartialResults = true
            request = req; recognizer = speech
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in req.append(buffer) }
            tapInstalled = true
            recognition = speech.recognitionTask(with: req) { [weak self] result, failure in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal == true, failed = failure != nil
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    if let text { self.transcript = String(text.prefix(16000)) }
                    if final || failed {
                        if failed && self.transcript.isEmpty { self.error = sidText("Не удалось распознать речь локально.", "Offline recognition failed.") }
                        self.stop()
                    }
                }
            }
            engine.prepare(); try engine.start(); listening = true
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard let self, self.generation == token else { return }; self.stop()
            }
        } catch { cancel(); self.error = sidText("Не удалось запустить локальный микрофон.", "Could not start local microphone.") }
    }
    // Keep only the preview text; explicit confirmation is required before use.
    func stop() {
        generation = UUID(); timeout?.cancel(); timeout = nil
        engine.stop(); if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio(); recognition?.cancel(); recognition = nil; request = nil; recognizer = nil
        if let prior { let s = AVAudioSession.sharedInstance(); try? s.setActive(false, options: .notifyOthersOnDeactivation); try? s.setCategory(prior.0, mode: prior.1, options: prior.2) }
        prior = nil; listening = false; pending = false
    }
    func cancel() { stop(); transcript = ""; error = nil }
}
