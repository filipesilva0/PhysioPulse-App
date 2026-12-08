import AVFoundation
import Foundation
import Observation

/// Records a session for the clinic's local AI (PhysioPulse plan, phase 2), the iPhone's version of src/lib/recorder.ts.
///
/// The microphone is read at 16 kHz mono 16-bit (what whisper wants) and sent to the **clinic server** every 30 s;
/// nothing is kept on the phone (only the last unsent pieces, in memory, while there's no connection). The server
/// queues it until the AI PC is free, then transcribes it and drafts the note (`server/src/routes/recordings.rs`).
/// The "audio" background mode keeps it recording with the screen locked.
@MainActor
@Observable
final class Recorder {
    enum State: Equatable { case idle, starting, recording, paused, finishing, error }

    private(set) var state: State = .idle
    private(set) var seconds = 0
    private(set) var level: Float = 0
    /// Pieces are waiting for the connection (recording goes on).
    private(set) var offline = false
    private(set) var error: String?
    private(set) var patientId: String?
    private(set) var patientName = ""
    /// The microphone is off and the end couldn't be sent yet (no connection): only "send again" or delete.
    private(set) var stopped = false
    /// Set when a recording reached the server in full (its length), for the "sent" alert.
    var sentSeconds: Int?

    var isActive: Bool { [.starting, .recording, .paused, .finishing].contains(state) }

    private var recordingId: String?
    private var engine: AVAudioEngine?
    private let capture = Capture()
    private var queue: [(n: Int, data: Data)] = []
    private var nextPiece = 0
    private var sending = false
    private var ticker: Task<Void, Never>?
    private var interruptions: NSObjectProtocol?
    private var configChanges: NSObjectProtocol?
    private var resets: NSObjectProtocol?

    private static let pieceBytes = 16_000 * 2 * 30

    // ───────── start ─────────

    /// `patientId` nil: quick record (8 Dec 2026), linked to a patient afterwards from Hoje › Por associar.
    func start(patientId: String?, name: String, template: String, appointmentId: String?) async throws {
        guard !isActive else { return }
        error = nil
        state = .starting
        do {
            guard await AVAudioApplication.requestRecordPermission() else {
                throw APIError.local("mic", "Permita o microfone ao PhysioPulse em Definições › PhysioPulse.", "Allow the microphone for PhysioPulse in Settings › PhysioPulse.")
            }
            let s = AVAudioSession.sharedInstance()
            // Keeps recording with the screen locked or another app open (UIBackgroundModes: audio); iOS shows the
            // red microphone indicator meanwhile. Bluetooth headsets may be used as the microphone.
            try s.setCategory(.record, mode: .default, options: [.allowBluetooth])
            try s.setActive(true)

            var body: [String: Any] = ["template": template, "blocks": NoteTemplates.blocks(template).map(\.json), "lang": Prefs.shared.lang.rawValue]
            body["appointment_id"] = appointmentId ?? NSNull()
            struct Started: Decodable { var id: String }
            let r = try await API.shared.send("POST", patientId.map { "/patients/\($0)/recordings" } ?? "/recordings", body, as: Started.self)
            recordingId = r.id
            self.patientId = patientId
            patientName = name
            nextPiece = 0
            queue = []
            try startEngine()
            state = .recording
            observeInterruptions()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    self?.tick()
                }
            }
        } catch {
            stopEngine()
            if let id = recordingId { _ = try? await API.shared.call("DELETE", "/recordings/\(id)") }
            reset()
            throw error
        }
    }

    /// `keep`: a restart in the middle of a recording keeps what was captured and not yet sent.
    private func startEngine(keep: Bool = false) throws {
        let e = AVAudioEngine()
        let input = e.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let conv = AVAudioConverter(from: inFormat, to: out) else {
            throw APIError.local("mic", "Não foi possível usar o microfone.", "Couldn’t use the microphone.")
        }
        if keep { capture.swap(converter: conv) } else { capture.reset(converter: conv, format: out) }
        let cap = capture
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { buf, _ in cap.add(buf) }
        e.prepare()
        try e.start()
        engine = e
    }

    private func stopEngine() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // ───────── while recording ─────────

    private func tick() {
        guard state == .recording || state == .paused || state == .finishing else { return }
        // The system can stop the audio engine on its own (screen lock with a route change, Siri, another app taking
        // the microphone): start it again, so a locked phone keeps recording (owner, 8 Dec 2026).
        if state == .recording, engine?.isRunning != true { restartEngine() }
        seconds = capture.seconds
        level = state == .recording ? capture.level : 0
        if capture.pendingBytes >= Self.pieceBytes { enqueue(capture.take()) }
        pump()
    }

    private func enqueue(_ d: Data) {
        guard !d.isEmpty else { return }
        queue.append((nextPiece, d))
        nextPiece += 1
    }

    /// Sends the pieces in order, one at a time. A failed send is tried again on the next tick (offline).
    private func pump() {
        guard !sending, let id = recordingId, let first = queue.first else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await API.shared.call("PUT", "/recordings/\(id)/chunks/\(first.n)", ["data": first.data.base64EncodedString()], timeout: 120)
                if queue.first?.n == first.n { queue.removeFirst() }
                offline = false
                if !queue.isEmpty { sending = false; pump() }
            } catch let e as APIError where e.status == 403 || e.status == 404 || e.status == 409 {
                fail(e.message)
            } catch {
                offline = true
            }
        }
    }

    /// Starts the microphone again after the system stopped it. A changed input (headset in or out) needs a new tap.
    private func restartEngine() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if let e = engine, (try? e.start()) != nil, e.isRunning { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        do { try startEngine(keep: true) } catch {} // tried again on the next tick
    }

    func pause() {
        guard state == .recording else { return }
        engine?.pause()
        capture.paused = true
        state = .paused
    }

    func resume() {
        guard state == .paused, !stopped, engine != nil else { return }
        capture.paused = false
        do { try engine?.start(); state = .recording } catch { fail(L("Não foi possível voltar a usar o microfone.", "Couldn’t use the microphone again.")) }
    }

    private func observeInterruptions() {
        interruptions = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                // A phone call: pause; when it ends, carry on.
                if type == .began, self.state == .recording { self.capture.paused = true; self.state = .paused }
                if type == .ended, self.state == .paused, !self.stopped { try? AVAudioSession.sharedInstance().setActive(true); self.resume() }
            }
        }
        configChanges = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let self, self.state == .recording { self.restartEngine() } }
        }
        resets = NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording || self.state == .paused else { return }
                try? AVAudioSession.sharedInstance().setCategory(.record, mode: .default, options: [.allowBluetooth])
                self.engine = nil
                if self.state == .recording { self.restartEngine() }
            }
        }
    }

    // ───────── the end ─────────

    /// Stops, sends what's left and tells the server it's complete. Returns the length in seconds.
    func finish() async throws -> Int {
        guard let id = recordingId, state == .recording || state == .paused else { return 0 }
        state = .finishing
        stopEngine()
        enqueue(capture.take())
        // Wait for the last pieces (up to 2 minutes with a poor connection).
        let until = Date().addingTimeInterval(120)
        while !queue.isEmpty && state == .finishing && Date() < until {
            pump()
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard state == .finishing else { throw APIError(status: 0, message: error ?? "", code: nil) }
        guard queue.isEmpty else {
            // Kept (in memory), so it can be sent again with a connection.
            stopped = true
            state = .paused
            throw APIError.offline
        }
        struct Done: Decodable { var seconds: Int? }
        do {
            let d = try await API.shared.send("POST", "/recordings/\(id)/finish", as: Done.self)
            let s = d.seconds ?? seconds
            reset()
            sentSeconds = s
            return s
        } catch let e as APIError where e.status == 0 {
            stopped = true
            state = .paused
            throw e
        } catch {
            fail(error.localizedDescription)
            throw error
        }
    }

    /// Delete: stops and removes everything sent so far (nothing is transcribed).
    func discard() async {
        guard state != .idle else { return }
        let id = recordingId
        stopEngine()
        reset()
        if let id { _ = try? await API.shared.call("DELETE", "/recordings/\(id)") }
    }

    func clearError() { if state == .error { reset() } }

    private func fail(_ message: String) {
        stopEngine()
        ticker?.cancel()
        error = message
        state = .error
    }

    private func reset() {
        ticker?.cancel(); ticker = nil
        for o in [interruptions, configChanges, resets].compactMap({ $0 }) { NotificationCenter.default.removeObserver(o) }
        interruptions = nil; configChanges = nil; resets = nil
        state = .idle
        seconds = 0; level = 0; offline = false; stopped = false
        queue = []; recordingId = nil
        capture.reset(converter: nil, format: nil)
    }
}

/// Audio from the microphone's thread, converted to 16 kHz mono Int16 and kept until it's sent.
private final class Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var format: AVAudioFormat?
    private var buffer = Data()
    private var samples = 0
    private var _level: Float = 0
    var paused = false

    func reset(converter: AVAudioConverter?, format: AVAudioFormat?) {
        lock.withLock { self.converter = converter; self.format = format; buffer = Data(); samples = 0; _level = 0; paused = false }
    }

    /// A new microphone format after a restart; the audio captured so far stays.
    func swap(converter: AVAudioConverter) {
        lock.withLock { self.converter = converter; paused = false }
    }

    func add(_ buf: AVAudioPCMBuffer) {
        guard !paused else { return }
        lock.lock(); defer { lock.unlock() }
        guard let converter, let format else { return }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 16_000 / buf.format.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        let n = Int(out.frameLength)
        guard n > 0, let p = out.int16ChannelData?[0] else { return }
        let samplesBuf = UnsafeBufferPointer(start: p, count: n)
        buffer.append(samplesBuf)
        samples += n
        var sum: Float = 0
        for s in samplesBuf { let f = Float(s) / 32768; sum += f * f }
        _level = min(1, sqrt(sum / Float(n)) * 4)
    }

    var seconds: Int { lock.withLock { samples / 16_000 } }
    var level: Float { lock.withLock { _level } }
    var pendingBytes: Int { lock.withLock { buffer.count } }
    func take() -> Data { lock.withLock { let d = buffer; buffer = Data(); return d } }
}
