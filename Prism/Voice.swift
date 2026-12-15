import SwiftUI
import AVFoundation
import Security

enum AssemblyAI {
    private static var keyQuery: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.example.wisp.voice",
        kSecAttrAccount as String: "assemblyAI"
    ] }

    static var key: String {
        if let previous = UserDefaults.standard.string(forKey: "assemblyKey") {
            _ = saveKey(previous)
            return previous
        }
        var query = keyQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func saveKey(_ value: String) -> Bool {
        let fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(keyQuery as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(keyQuery.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        if status == errSecSuccess { UserDefaults.standard.removeObject(forKey: "assemblyKey") }
        return status == errSecSuccess
    }

    /// Dictation API: returns cleaned-up, send-ready text.
    static func transcribe(wav: Data) async throws -> String {
        var r = URLRequest(url: URL(string: "https://dictation.assemblyai.com/v1/transcribe/live")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 90
        let credential = key
        guard !credential.isEmpty else { throw APIError(message: "Add your AssemblyAI key in Settings to use voice.") }
        r.setValue(credential, forHTTPHeaderField: "Authorization")
        let boundary = "prism-\(UUID().uuidString)"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func s(_ x: String) { body.append(Data(x.utf8)) }
        s("--\(boundary)\r\nContent-Disposition: form-data; name=\"config\"\r\nContent-Type: application/json\r\n\r\n{}\r\n")
        s("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"clip.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(wav)
        s("\r\n--\(boundary)--\r\n")
        r.httpBody = body
        let (d, resp) = try await URLSession.shared.data(for: r)
        let j = JSONValue.parse(d)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 300 {
            throw APIError(message: j?["detail"]?.string ?? j?["error"]?.string ?? "Transcription failed (\(http.statusCode))")
        }
        let cleaned = j?["llm_response"]?.string ?? ""
        return cleaned.isEmpty ? (j?["text"]?.string ?? "") : cleaned
    }

    static func speech(_ text: String, voice: String) async throws -> Data {
        var r = URLRequest(url: URL(string: "https://tts.us.assemblyai.com/v1/speech")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        let credential = key
        guard !credential.isEmpty else { throw APIError(message: "Add your AssemblyAI key in Settings to use voice.") }
        r.setValue(credential, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: JSONValue = ["text": .string(text), "voice_id": .string(voice), "container": "wav", "stream": false]
        r.httpBody = body.data
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 300 {
            throw APIError(message: JSONValue.parse(d)?["detail"]?.string ?? "Speech failed (\(http.statusCode))")
        }
        return d
    }

    static func wav(pcm16 samples: Data, sampleRate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(Data("RIFF".utf8)); u32(UInt32(36 + samples.count)); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(UInt32(samples.count)); d.append(samples)
        return d
    }
}

/// Measure short slices of the exact mono PCM sent for transcription. A tap
/// callback can contain several syllables, especially on Bluetooth routes.
enum VoiceMeter {
    static func bars(_ samples: UnsafeBufferPointer<Int16>) -> [CGFloat] {
        var bars: [CGFloat] = []
        for start in stride(from: 0, to: samples.count, by: 480) {
            let end = min(start + 480, samples.count)
            var power: Float = 0
            var peak: Float = 0
            for i in start..<end {
                let amplitude = abs(Float(samples[i]) / 32768)
                power += amplitude * amplitude
                peak = max(peak, amplitude)
            }
            let rms = sqrt(power / Float(end - start))
            let db = 20 * log10(max(0.00001, 0.72 * rms + 0.28 * peak))
            // Keep quiet speech visible even with the low input gain of measurement mode.
            bars.append(CGFloat(min(1, max(0, (db + 76) / 60))))
        }
        return bars
    }
}

/// Session activation and engine startup can block for a route change. Serialize
/// them away from the main actor so even the first mic tap gets immediate UI.
private actor Microphone {
    private var engine: AVAudioEngine?
    private var active: UUID?

    func start(_ id: UUID, receive: @escaping @Sendable (Data, [CGFloat]) -> Void) throws {
        if let active { stop(active) }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        active = id
        do {
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0,
                  let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: format, to: output)
            else { throw APIError(message: "No microphone input is available.") }
            let ratio = output.sampleRate / format.sampleRate
            self.engine = engine
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
                guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
                var fed = false
                var error: NSError?
                converter.convert(to: out, error: &error) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return buffer
                }
                guard error == nil, let samples = out.int16ChannelData?[0], out.frameLength > 0 else { return }
                let count = Int(out.frameLength)
                let levels = VoiceMeter.bars(UnsafeBufferPointer(start: samples, count: count))
                receive(Data(bytes: samples, count: count * 2), levels)
            }
            engine.prepare()
            try engine.start()
        } catch {
            stop(id)
            throw error
        }
    }

    func stop(_ id: UUID) {
        guard active == id else { return }
        active = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

@MainActor @Observable
final class Dictation {
    enum Phase { case idle, starting, recording, transcribing }
    private(set) var phase: Phase = .idle
    private(set) var levels: [CGFloat] = Array(repeating: 0, count: 64)
    var error: String?
    private(set) var elapsed: TimeInterval = 0

    @ObservationIgnored private let microphone = Microphone()
    @ObservationIgnored private var pcm = Data()
    @ObservationIgnored private var sessionID: UUID?
    @ObservationIgnored private var transcription: Task<String, Error>?

    func start() {
        guard phase == .idle else { return }
        let id = UUID()
        sessionID = id
        error = nil
        elapsed = 0
        pcm = Data()
        levels = Array(repeating: 0, count: 64)
        phase = .starting
        Task { [weak self] in
            guard let self else { return }
            if AVAudioApplication.shared.recordPermission != .granted {
                let allowed = await AVAudioApplication.requestRecordPermission()
                guard sessionID == id else { return }
                guard allowed else {
                    error = "Allow microphone access in Settings to dictate."
                    cancel()
                    return
                }
            }
            guard sessionID == id else { return }
            do {
                try await microphone.start(id) { [weak self] data, bars in
                    Task { @MainActor in
                        guard let self, self.sessionID == id, self.phase == .starting || self.phase == .recording else { return }
                        self.pcm.append(data)
                        self.levels = Array((self.levels + bars).suffix(64))
                        let seconds = self.pcm.count / 32_000
                        if Int(self.elapsed) != seconds { self.elapsed = Double(seconds) }
                    }
                }
                guard sessionID == id else { await microphone.stop(id); return }
                phase = .recording
            } catch {
                guard sessionID == id else { return }
                self.error = error.localizedDescription
                cancel()
            }
        }
    }

    func finish() async -> String {
        guard phase == .recording, let id = sessionID else { return "" }
        phase = .transcribing
        // Release the hardware in parallel with preparing and sending the audio.
        Task { await microphone.stop(id) }
        defer {
            if sessionID == id {
                phase = .idle
                sessionID = nil
                transcription = nil
                pcm = Data()
            }
        }
        guard pcm.count > 8000 else { return "" }
        let job = Task.detached(priority: .userInitiated) { [pcm] in
            try Task.checkCancellation()
            return try await AssemblyAI.transcribe(wav: AssemblyAI.wav(pcm16: pcm, sampleRate: 16_000))
        }
        transcription = job
        do {
            let text = try await job.value
            return sessionID == id ? text : ""
        } catch {
            if sessionID == id && !job.isCancelled { self.error = error.localizedDescription }
            return ""
        }
    }

    func cancel() {
        guard let id = sessionID else { return }
        sessionID = nil
        transcription?.cancel()
        transcription = nil
        phase = .idle
        pcm = Data()
        Task { await microphone.stop(id) }
    }
}

/// ChatGPT-style recording bar.
struct VoiceBar: View {
    var dictation: Dictation
    var onCancel: () -> Void
    var onDone: () -> Void
    var onSend: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onCancel) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Cancel dictation")

            ZStack {
                if dictation.phase == .starting || dictation.phase == .transcribing {
                    Text(dictation.phase == .starting ? "Starting mic…" : "Transcribing").font(.subheadline.weight(.medium)).shimmer(true)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else {
                    Waveform(levels: dictation.levels).frame(height: 30).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.snappy, value: dictation.phase)

            if dictation.phase == .recording {
                Text(Duration.seconds(dictation.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            Button(action: onDone) {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
            }
            .buttonStyle(PressableStyle())
            .disabled(dictation.phase != .recording)
            .accessibilityLabel("Transcribe to draft")

            Button(action: onSend) {
                Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(WispTheme.paper)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(WispTheme.accent))
            }
            .buttonStyle(PressableStyle())
            .disabled(dictation.phase != .recording)
            .accessibilityLabel("Transcribe and send")
        }
        .padding(.vertical, 2)
    }
}

struct Waveform: View {
    let levels: [CGFloat]
    var body: some View {
        let samples = levels.map { Float($0) }
        AnimatedShaderCapsule { time in
            ShaderLibrary.wispVoice(.boundingRect, .float(time), .floatArray(samples))
        }
        .frame(maxWidth: .infinity)
        .transaction { $0.animation = nil }
        .accessibilityLabel("Microphone level")
        .accessibilityValue(Double(levels.last ?? 0).formatted(.percent.precision(.fractionLength(0))))
    }
}

/// Reads assistant replies aloud with AssemblyAI TTS (falls back to system voice).
@MainActor @Observable
final class Speaker: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    var speakingID: UUID?
    var loadingID: UUID?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var synth: AVSpeechSynthesizer?
    @ObservationIgnored private var utterance: AVSpeechUtterance?
    @ObservationIgnored private var playback: CheckedContinuation<Bool, Never>?

    // Start with a short natural phrase, then prepare one longer passage while
    // the previous passage plays. Do not silently drop the end of a long answer.
    static func passages(_ text: String) -> [String] {
        var result: [String] = []
        var rest = text[...]
        while !rest.isEmpty {
            let limit = result.isEmpty ? 260 : 2000
            let window = rest.prefix(limit)
            if window.endIndex == rest.endIndex { result.append(String(rest)); break }
            let latter = window.dropFirst(limit / 3)
            let cut = latter.lastIndex(where: { ".!?。！？\n".contains($0) }) ??
                latter.lastIndex(where: \.isWhitespace) ?? window.index(before: window.endIndex)
            let next = rest.index(after: cut)
            result.append(String(rest[..<next]))
            rest = rest[next...]
        }
        return result
    }

    func toggle(_ id: UUID, text: String) {
        if speakingID == id || loadingID == id { stop(); return }
        stop()
        let chunks = Self.passages(Self.clean(text))
        guard !chunks.isEmpty else { return }
        loadingID = id
        task = Task {
            let voice = UserDefaults.standard.string(forKey: "ttsVoice") ?? "aai-kyla"
            var current = 0
            do {
                var data = try await AssemblyAI.speech(chunks[0], voice: voice)
                try Task.checkCancellation()
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                while current < chunks.count {
                    try Task.checkCancellation()
                    let p = try AVAudioPlayer(data: data)
                    p.delegate = self
                    player = p
                    loadingID = nil
                    speakingID = id
                    let next = current + 1
                    async let queued: Data? = next < chunks.count ? AssemblyAI.speech(chunks[next], voice: voice) : nil
                    let played = await withCheckedContinuation { continuation in
                        playback = continuation
                        if !p.play() { finishPlayback(false) }
                    }
                    try Task.checkCancellation()
                    guard played else { throw APIError(message: "Couldn’t play audio.") }
                    current = next
                    if let nextData = try await queued { data = nextData }
                }
                stop()
            } catch {
                guard !Task.isCancelled else { return }
                loadingID = nil
                speakingID = id
                let reader = AVSpeechSynthesizer()
                let speech = AVSpeechUtterance(string: chunks.dropFirst(current).joined())
                reader.delegate = self
                synth = reader
                utterance = speech
                reader.speak(speech)
            }
        }
    }

    private func finishPlayback(_ success: Bool) {
        let continuation = playback
        playback = nil
        continuation?.resume(returning: success)
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        finishPlayback(false)
        synth?.stopSpeaking(at: .immediate)
        synth = nil
        utterance = nil
        speakingID = nil
        loadingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) {
        let key = ObjectIdentifier(p)
        Task { @MainActor in
            guard let player = self.player, ObjectIdentifier(player) == key else { return }
            self.finishPlayback(successfully)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish speech: AVSpeechUtterance) {
        let key = ObjectIdentifier(speech)
        Task { @MainActor in
            guard let utterance = self.utterance, ObjectIdentifier(utterance) == key else { return }
            self.stop()
        }
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "[Interactive view]", with: " ")
            .replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\$\$[\s\S]*?\$\$"#, with: " (equation) ", options: .regularExpression)
            .replacingOccurrences(of: #"\$[^$\n]+\$"#, with: " (formula) ", options: .regularExpression)
            .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[#*_`>|]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
