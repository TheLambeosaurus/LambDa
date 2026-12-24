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
        speakingMessageID = messageID
        synth.speak(utterance)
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
