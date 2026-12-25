import Foundation
import AVFoundation
import Speech

@MainActor final class IOSVoiceController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var isLiveVoiceActive = false
    @Published var liveVoicePhase = ""
    @Published var voiceError = ""
    @Published var speakingMessageID: UUID? = nil

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)
    private let synth = AVSpeechSynthesizer()
    private var prefix = ""
    private var onUpdate: ((String) -> Void)?
    private var onLiveSubmit: ((String) -> Void)?
    private var liveBuffer = ""
    private var silenceTimer: Task<Void, Never>? = nil

    override init() {
        super.init()
        synth.delegate = self
    }

    func toggleDictation(currentText: String, onUpdate: @escaping (String) -> Void) {
        if isListening { stopDictation(); return }
        stopSpeaking()
        self.prefix = currentText
        self.onUpdate = onUpdate
        self.voiceError = ""

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard status == .authorized else {
                    self.voiceError = "Allow Speech Recognition for LambDa in iPhone Settings."
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if granted { self.startListening() }
                        else { self.voiceError = "Allow Microphone access for LambDa in iPhone Settings." }
                    }
                }
            }
        }
    }

    private func startListening() {
        stopDictation()
        guard let recognizer, recognizer.isAvailable else {
            voiceError = "Voice dictation is temporarily unavailable."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            voiceError = error.localizedDescription
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        recognitionRequest = req

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0 && format.sampleRate > 0 else {
            voiceError = "No active microphone input available right now."
            stopDictation()
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
        } catch {
            voiceError = error.localizedDescription
            stopDictation()
            return
        }

        recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, err in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let spoken = result.bestTranscription.formattedString
                    let sep = (self.prefix.isEmpty || self.prefix.hasSuffix(" ")) ? "" : " "
                    self.onUpdate?(self.prefix + sep + spoken)
                    if result.isFinal { self.stopDictation() }
                }
                if err != nil && self.isListening { self.stopDictation() }
            }
        }
    }

    func stopDictation() {
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func toggleReadAloud(messageID: UUID, text: String) {
        if speakingMessageID == messageID { stopSpeaking(); return }
        stopDictation()
        stopSpeaking()
        let clean = text
            .replacingOccurrences(of: "```[\\s\\S]*?```", with: " code snippet ", options: .regularExpression)
            .replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "[#*`_~>]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        let u = AVSpeechUtterance(string: String(clean.prefix(5000)))
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        let langPrefix = String(Locale.current.identifier.prefix(2)).lowercased()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix(langPrefix) }
        u.voice = voices.first(where: { $0.quality == .premium }) ?? voices.first(where: { $0.quality == .enhanced })
        speakingMessageID = messageID
        synth.speak(u)
    }

    func toggleLiveVoice(onSubmit: @escaping (String) -> Void) {
        if isLiveVoiceActive {
            stopLiveVoice()
            return
        }
        isLiveVoiceActive = true
        onLiveSubmit = onSubmit
        startLiveListeningTurn()
    }

    func startLiveListeningTurn() {
        guard isLiveVoiceActive else { return }
        silenceTimer?.cancel()
        stopSpeaking()
        liveBuffer = ""
        liveVoicePhase = "Listening…"
        toggleDictation(currentText: "") { [weak self] text in
            guard let self, self.isLiveVoiceActive else { return }
            self.liveBuffer = text
            self.silenceTimer?.cancel()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            self.silenceTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1650))
                guard let self, !Task.isCancelled, self.isLiveVoiceActive else { return }
                let final = self.liveBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !final.isEmpty else { return }
                self.stopDictation()
                self.liveVoicePhase = "Thinking…"
                self.onLiveSubmit?(final)
            }
        }
    }

    func speakLiveReply(_ reply: IOSMessage) {
        guard isLiveVoiceActive else { return }
        liveVoicePhase = "Speaking…"
        toggleReadAloud(messageID: reply.id, text: reply.content)
    }

    func stopLiveVoice() {
        silenceTimer?.cancel()
        silenceTimer = nil
        isLiveVoiceActive = false
        liveVoicePhase = ""
        stopDictation()
        stopSpeaking()
    }

    func stopSpeaking() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        speakingMessageID = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speakingMessageID = nil
            if self.isLiveVoiceActive {
                try? await Task.sleep(for: .milliseconds(350))
                if self.isLiveVoiceActive { self.startLiveListeningTurn() }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingMessageID = nil }
    }
}
