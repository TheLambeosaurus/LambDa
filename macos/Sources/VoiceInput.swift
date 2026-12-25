import Foundation
import AVFoundation
import Speech

// MARK: - On-Device Push-to-Talk Voice Dictation (Free & Offline via macOS Speech)

@MainActor final class VoiceInputController: ObservableObject {
    @Published var isListening = false
    @Published var statusMessage = ""
    @Published var audioLevel: Float = 0

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale.current)
    private var onTranscript: ((String) -> Void)?
    private var prefixText = ""

    func toggle(currentText: String, onUpdate: @escaping (String) -> Void) {
        if isListening {
            stop()
            return
        }
        prefixText = currentText
        onTranscript = onUpdate
        statusMessage = ""

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch authStatus {
                case .authorized:
                    self.requestMicAndStart()
                case .denied, .restricted:
                    self.statusMessage = "Enable Speech Recognition for LambDa in System Settings → Privacy & Security."
                case .notDetermined:
                    self.statusMessage = "Speech recognition permission not granted."
                @unknown default:
                    self.statusMessage = "Speech recognition unavailable."
                }
            }
        }
    }

    private func requestMicAndStart() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if granted {
                    self.beginListening()
                } else {
                    self.statusMessage = "Enable Microphone access for LambDa in System Settings → Privacy & Security."
                }
            }
        }
    }

    private func beginListening() {
        stop()
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            statusMessage = "Speech recognizer unavailable on this Mac."
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0 && format.sampleRate > 0 else {
            statusMessage = "No active microphone input device detected on this Mac."
            stop()
            return
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            if let ch = buffer.floatChannelData?[0] {
                let frameCount = Int(buffer.frameLength)
                var sum: Float = 0
                for i in 0..<frameCount { sum += abs(ch[i]) }
                let avg = frameCount > 0 ? min(1.0, (sum / Float(frameCount)) * 8.0) : 0
                Task { @MainActor [weak self] in self?.audioLevel = avg }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
            statusMessage = recognizer.supportsOnDeviceRecognition ? "Listening on-device…" : "Listening…"
        } catch {
            statusMessage = "Could not start microphone: \(error.localizedDescription)"
            stop()
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let spoken = result.bestTranscription.formattedString
                    let sep = (self.prefixText.isEmpty || self.prefixText.hasSuffix(" ") || self.prefixText.hasSuffix("\n")) ? "" : " "
                    self.onTranscript?(self.prefixText + sep + spoken)
                    if result.isFinal {
                        self.stop()
                    }
                }
                if let error, self.isListening {
                    let msg = error.localizedDescription
                    if !msg.lowercased().contains("cancel") {
                        self.statusMessage = msg
                    }
                    self.stop()
                }
            }
        }
    }

    func stop() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        audioLevel = 0
    }
}

// MARK: - Friendly On-Device Read-Aloud Controller (AVSpeechSynthesizer)

@MainActor final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var speakingMessageID: UUID? = nil
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    nonisolated static func cleanForSpeech(_ text: String) -> String {
        text
            .replacingOccurrences(of: "```[\\s\\S]*?```", with: " code snippet ", options: .regularExpression)
            .replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "[#*`_~>]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func toggle(messageID: UUID, text: String) {
        if speakingMessageID == messageID {
            stop()
            return
        }
        stop()
        // Strip markdown syntax so reading aloud sounds natural and pleasant
        let clean = Self.cleanForSpeech(text)
        guard !clean.isEmpty else { return }

        let utterance = AVSpeechUtterance(string: String(clean.prefix(6000)))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.voice = Self.preferredNaturalVoice()
        speakingMessageID = messageID
        synth.speak(utterance)
    }

    static func preferredNaturalVoice() -> AVSpeechSynthesisVoice? {
        let lang = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        let prefix = String(lang.prefix(2)).lowercased()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix(prefix) }
        return voices.first(where: { $0.quality == .premium })
            ?? voices.first(where: { $0.quality == .enhanced })
            ?? AVSpeechSynthesisVoice(language: lang)
    }

    func stop() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
        speakingMessageID = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingMessageID = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingMessageID = nil }
    }
}


// MARK: - Hands-Free Conversational Voice Chat Controller (Auto-Pause Send + Streaming Sentence TTS)

@MainActor final class LiveVoiceChatController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Phase: String {
        case off = "Off"
        case listening = "Listening…"
        case thinking = "Thinking…"
        case speaking = "Speaking…"
    }

    @Published var isActive = false
    @Published var phase: Phase = .off
    @Published var liveTranscript = ""
    @Published var statusMessage = ""

    private let voice = VoiceInputController()
    private let synth = AVSpeechSynthesizer()
    private var silenceTimer: Task<Void, Never>? = nil
    private var spokenOffset = 0
    private var queuedUtterances = 0
    private var awaitingFinalFlush = false
    private var onSubmitPrompt: ((String) -> Void)? = nil

    override init() {
        super.init()
        synth.delegate = self
    }

    func toggle(onSubmit: @escaping (String) -> Void) {
        if isActive {
            stop()
            return
        }
        isActive = true
        onSubmitPrompt = onSubmit
        statusMessage = ""
        startListeningTurn()
    }

    func startListeningTurn() {
        guard isActive else { return }
        silenceTimer?.cancel()
        stopSpeakingOnly()
        liveTranscript = ""
        phase = .listening
        statusMessage = "Listening — speak naturally, pause to send"

        voice.toggle(currentText: "") { [weak self] text in
            guard let self, self.isActive else { return }
            self.liveTranscript = text
            self.scheduleSilenceSubmit(latestText: text)
        }
    }

    private func scheduleSilenceSubmit(latestText: String) {
        silenceTimer?.cancel()
        let trimmed = latestText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        silenceTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1650))
            guard let self, !Task.isCancelled, self.isActive, self.phase == .listening else { return }
            let final = self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !final.isEmpty else { return }
            self.voice.stop()
            self.phase = .thinking
            self.statusMessage = "Sending: \"\(final.prefix(50))\""
            self.spokenOffset = 0
            self.queuedUtterances = 0
            self.awaitingFinalFlush = true
            self.onSubmitPrompt?(final)
        }
    }

    func consumeStreamingDraft(_ fullDraft: String) {
        guard isActive, phase == .thinking || phase == .speaking else { return }
        let cleaned = SpeechReader.cleanForSpeech(fullDraft)
        guard cleaned.count > spokenOffset + 12 else { return }
        let startIdx = cleaned.index(cleaned.startIndex, offsetBy: min(spokenOffset, cleaned.count))
        let tail = String(cleaned[startIdx...])
        if let boundary = tail.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let endIdx = tail.index(after: boundary)
            let chunk = String(tail[..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if chunk.count >= 6 {
                spokenOffset += tail.distance(from: tail.startIndex, to: endIdx)
                enqueueSpeech(chunk)
            }
        }
    }

    func finishAssistantReply(_ fullText: String) {
        guard isActive else { return }
        let cleaned = SpeechReader.cleanForSpeech(fullText)
        if cleaned.count > spokenOffset {
            let startIdx = cleaned.index(cleaned.startIndex, offsetBy: min(spokenOffset, cleaned.count))
            let remainder = String(cleaned[startIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty {
                spokenOffset = cleaned.count
                enqueueSpeech(remainder)
            }
        }
        awaitingFinalFlush = false
        if queuedUtterances == 0 && !synth.isSpeaking {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                if self.isActive && self.phase != .listening {
                    self.startListeningTurn()
                }
            }
        }
    }

    func interruptAndListen() {
        guard isActive else { return }
        stopSpeakingOnly()
        startListeningTurn()
    }

    private func enqueueSpeech(_ text: String) {
        phase = .speaking
        statusMessage = "Speaking… (click to interrupt)"
        let u = AVSpeechUtterance(string: String(text.prefix(1200)))
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        u.voice = SpeechReader.preferredNaturalVoice()
        queuedUtterances += 1
        synth.speak(u)
    }

    private func stopSpeakingOnly() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        queuedUtterances = 0
        spokenOffset = 0
        awaitingFinalFlush = false
    }

    func stop() {
        silenceTimer?.cancel()
        silenceTimer = nil
        voice.stop()
        stopSpeakingOnly()
        isActive = false
        phase = .off
        liveTranscript = ""
        statusMessage = ""
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.queuedUtterances = max(0, self.queuedUtterances - 1)
            if self.isActive && self.queuedUtterances == 0 && !self.awaitingFinalFlush && !synthesizer.isSpeaking {
                try? await Task.sleep(for: .milliseconds(350))
                if self.isActive && self.phase == .speaking {
                    self.startListeningTurn()
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.queuedUtterances = 0 }
    }
}
