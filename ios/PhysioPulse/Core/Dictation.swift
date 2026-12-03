import AVFoundation
import Foundation
import Observation
import Speech

/// Dictating a note on the iPhone itself. Apple's speech recognition runs **on the device only**
/// (`requiresOnDeviceRecognition`): the audio and the text never leave the phone (CLAUDE.md rule 4). If this
/// iPhone can't do it on the device for the language, dictation says so and stays off (never Apple's servers).
@MainActor
@Observable
final class Dictation {
    private(set) var listening = false
    private(set) var error: String?
    /// What has been heard so far in this go (replaced as recognition improves).
    private(set) var heard = ""

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    /// The on-device recogniser for the app's language: Portugal first, then Brazil (same words, different accent).
    private func recogniser() -> SFSpeechRecognizer? {
        let ids = Prefs.shared.lang == .pt ? ["pt-PT", "pt-BR"] : ["en-GB", "en-US"]
        for id in ids {
            if let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.supportsOnDeviceRecognition, r.isAvailable { return r }
        }
        return nil
    }

    func start() async {
        guard !listening else { return }
        error = nil
        heard = ""
        let auth: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard auth == .authorized else {
            error = L("Permita o reconhecimento de voz ao PhysioPulse em Definições › PhysioPulse.", "Allow speech recognition for PhysioPulse in Settings › PhysioPulse.")
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = L("Permita o microfone ao PhysioPulse em Definições › PhysioPulse.", "Allow the microphone for PhysioPulse in Settings › PhysioPulse.")
            return
        }
        guard let rec = recogniser() else {
            error = L("Este iPhone não consegue ditar em português sem enviar a voz para fora. Descarregue o idioma em Definições › Geral › Teclado › Ditado, ou escreva a nota.",
                      "This iPhone can’t dictate in English without sending your voice out. Download the language in Settings › General › Keyboard › Dictation, or type the note.")
            return
        }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement, options: .duckOthers)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = true
            req.addsPunctuation = true
            let e = AVAudioEngine()
            let input = e.inputNode
            let fmt = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { buf, _ in req.append(buf) }
            e.prepare()
            try e.start()
            engine = e
            request = req
            listening = true
            task = rec.recognitionTask(with: req) { [weak self] result, err in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal ?? false
                Task { @MainActor in
                    guard let self else { return }
                    if let text { self.heard = text }
                    if err != nil || final { self.stop() }
                }
            }
        } catch {
            stop()
            self.error = L("Não foi possível usar o microfone.", "Couldn’t use the microphone.")
        }
    }

    func stop() {
        guard listening || engine != nil else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
