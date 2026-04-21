import AVFoundation
import Foundation
import Speech
import WhisperKit

struct VoiceCaptureUpdate: Equatable {
    let transcript: String
    let isFinal: Bool
}

struct VoiceAudioChunkUpdate: Equatable {
    let audioBase64: String
    let sequence: Int
    let sampleRateHz: Int
    let channelCount: Int
    let isSilent: Bool

    init(audioBase64: String, sequence: Int, sampleRateHz: Int, channelCount: Int = 1, isSilent: Bool) {
        self.audioBase64 = audioBase64
        self.sequence = sequence
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
        self.isSilent = isSilent
    }
}

enum VoicePlaybackResult: Equatable {
    case finished
    case cancelled
}

typealias VoicePlaybackObserver = @MainActor (VoicePlaybackResult) -> Void

protocol VoiceAssistantHandling: AnyObject {
    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws
    func stopListening() async
    func speak(_ text: String) async
    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async
    func stopSpeaking() async
}

extension VoiceAssistantHandling {
    func startListening(eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void) async throws {
        try await startListening(eventHandler: eventHandler, audioChunkHandler: nil, errorHandler: nil)
    }

    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        await speak(text)
        Task { @MainActor in
            playbackObserver(.finished)
        }
    }
}

enum VoiceAssistantError: LocalizedError {
    case speechRecognizerUnavailable
    case speechRecognitionDenied
    case microphoneDenied
    case whisperRecordingFailed
    case whisperTranscriptionFailed

    var errorDescription: String? {
        switch self {
        case .speechRecognizerUnavailable:
            return "Speech recognition is unavailable on this device right now."
        case .speechRecognitionDenied:
            return "Enable Speech Recognition permission in Settings to use voice input."
        case .microphoneDenied:
            return "Enable Microphone permission in Settings to use voice input."
        case .whisperRecordingFailed:
            return "Whisper could not start recording audio on this device."
        case .whisperTranscriptionFailed:
            return "Whisper could not transcribe the recorded audio. Try again or switch back to native iOS speech recognition."
        }
    }
}

@MainActor
final class AppVoiceAssistant: VoiceAssistantHandling {
    private let nativeAssistant = NativeSpeechVoiceAssistant()
    private let whisperAssistant = WhisperVoiceAssistant()
    private weak var activeInputAssistant: VoiceAssistantHandling?

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        let assistant = currentInputAssistant()
        activeInputAssistant = assistant
        try await assistant.startListening(eventHandler: eventHandler, audioChunkHandler: audioChunkHandler, errorHandler: errorHandler)
    }

    func stopListening() async {
        await activeInputAssistant?.stopListening()
        activeInputAssistant = nil
    }

    func speak(_ text: String) async {
        await speak(text, playbackObserver: { _ in })
    }

    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        await nativeAssistant.speak(text, playbackObserver: playbackObserver)
    }

    func stopSpeaking() async {
        await nativeAssistant.stopSpeaking()
    }

    private func currentInputAssistant() -> VoiceAssistantHandling {
        let rawValue = UserDefaults.standard.string(forKey: RelaySettings.voiceInputBackendKey)
        let backend = VoiceInputBackend(rawValue: rawValue ?? "") ?? .native
        switch backend {
        case .native:
            return nativeAssistant
        case .whisper:
            return whisperAssistant
        }
    }
}

@MainActor
final class NativeSpeechVoiceAssistant: NSObject, VoiceAssistantHandling {
    private let audioEngine = AVAudioEngine()
    private let speechSynthesizer = AVSpeechSynthesizer()
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale.current)
    private var playbackObservers: [ObjectIdentifier: VoicePlaybackObserver] = [:]
    private var audioChunkSequence = 0

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    override init() {
        super.init()
        speechSynthesizer.delegate = self
    }

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            throw VoiceAssistantError.speechRecognizerUnavailable
        }

        let speechStatus = await requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            throw VoiceAssistantError.speechRecognitionDenied
        }

        let microphoneGranted = await requestMicrophonePermission()
        guard microphoneGranted else {
            throw VoiceAssistantError.microphoneDenied
        }

        stopCurrentRecognition()
        speechSynthesizer.stopSpeaking(at: .immediate)

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        recognitionRequest = request
        audioChunkSequence = 0

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            guard let self, let audioChunkHandler,
                  let audioBase64 = Self.encodeAudioChunk(buffer: buffer) else { return }
            self.audioChunkSequence += 1
            let update = VoiceAudioChunkUpdate(
                audioBase64: audioBase64,
                sequence: self.audioChunkSequence,
                sampleRateHz: Int(recordingFormat.sampleRate),
                channelCount: 1,
                isSilent: false
            )
            Task { @MainActor in
                audioChunkHandler(update)
            }
        }

        audioEngine.prepare()
        try audioEngine.start()

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }

            if let result {
                let update = VoiceCaptureUpdate(
                    transcript: result.bestTranscription.formattedString,
                    isFinal: result.isFinal
                )

                Task { @MainActor in
                    eventHandler(update)
                }

                if result.isFinal {
                    Task { @MainActor in
                        await self.stopListening()
                    }
                }
            }

            if error != nil {
                Task { @MainActor in
                    await self.stopListening()
                    if let error {
                        errorHandler?(error)
                    }
                }
            }
        }
    }

    func stopListening() async {
        stopCurrentRecognition()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func speak(_ text: String) async {
        await speak(text, playbackObserver: { _ in })
    }

    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            playbackObserver(.finished)
            return
        }
        speechSynthesizer.stopSpeaking(at: .immediate)
        let utterance = makeConversationalUtterance(for: body)
        playbackObservers[ObjectIdentifier(utterance)] = playbackObserver
        speechSynthesizer.speak(utterance)
    }

    func stopSpeaking() async {
        speechSynthesizer.stopSpeaking(at: .immediate)
        if !speechSynthesizer.isSpeaking, !playbackObservers.isEmpty {
            notifyAllPlaybackObservers(.cancelled)
        }
    }

    private func stopCurrentRecognition() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
    }

    private static func encodeAudioChunk(buffer: AVAudioPCMBuffer) -> String? {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return nil }

        if let int16Data = buffer.int16ChannelData?.pointee {
            let data = Data(bytes: int16Data, count: frameLength * MemoryLayout<Int16>.size)
            return data.base64EncodedString()
        }

        if let floatData = buffer.floatChannelData?.pointee {
            var samples = [Int16]()
            samples.reserveCapacity(frameLength)
            for index in 0..<frameLength {
                let clamped = max(-1.0, min(1.0, floatData[index]))
                samples.append(Int16(clamped * Float(Int16.max)))
            }
            let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
            return data.base64EncodedString()
        }

        return nil
    }

    private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func notifyPlaybackObserver(for utterance: AVSpeechUtterance, result: VoicePlaybackResult) {
        let identifier = ObjectIdentifier(utterance)
        guard let playbackObserver = playbackObservers.removeValue(forKey: identifier) else { return }
        Task { @MainActor in
            playbackObserver(result)
        }
    }

    private func notifyAllPlaybackObservers(_ result: VoicePlaybackResult) {
        let observers = playbackObservers.values
        playbackObservers.removeAll()
        for playbackObserver in observers {
            Task { @MainActor in
                playbackObserver(result)
            }
        }
    }

    private func makeConversationalUtterance(for text: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.47
        utterance.pitchMultiplier = 1.05
        utterance.prefersAssistiveTechnologySettings = true
        utterance.voice = bestAvailableVoice()
        return utterance
    }

    private func bestAvailableVoice() -> AVSpeechSynthesisVoice? {
        let currentIdentifier = Locale.current.identifier
        let currentLanguageCode = Locale.current.language.languageCode?.identifier ?? "en"
        let voices = AVSpeechSynthesisVoice.speechVoices()

        return voices.first(where: { $0.language == currentIdentifier && $0.quality == .enhanced })
            ?? voices.first(where: { $0.language.hasPrefix(currentLanguageCode) && $0.quality == .enhanced })
            ?? AVSpeechSynthesisVoice(language: currentIdentifier)
            ?? AVSpeechSynthesisVoice(language: currentLanguageCode)
    }
}

extension NativeSpeechVoiceAssistant: @preconcurrency AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        notifyPlaybackObserver(for: utterance, result: .finished)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        notifyPlaybackObserver(for: utterance, result: .cancelled)
    }
}

@MainActor
final class WhisperVoiceAssistant: NSObject, VoiceAssistantHandling {
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var audioRecorder: AVAudioRecorder?
    private var recordedFileURL: URL?
    private var eventHandler: (@MainActor (VoiceCaptureUpdate) -> Void)?
    private var errorHandler: (@MainActor (Error) -> Void)?
    private var whisperKit: WhisperKit?
    private var playbackObservers: [ObjectIdentifier: VoicePlaybackObserver] = [:]

    override init() {
        super.init()
        speechSynthesizer.delegate = self
    }

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        let microphoneGranted = await requestMicrophonePermission()
        guard microphoneGranted else {
            throw VoiceAssistantError.microphoneDenied
        }

        await stopListening()
        speechSynthesizer.stopSpeaking(at: .immediate)
        self.eventHandler = eventHandler
        self.errorHandler = errorHandler
        _ = audioChunkHandler

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-whisper-\(UUID().uuidString)")
            .appendingPathExtension("m4a")

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]

        do {
            let recorder = try AVAudioRecorder(url: outputURL, settings: settings)
            recorder.record()
            audioRecorder = recorder
            recordedFileURL = outputURL
        } catch {
            throw VoiceAssistantError.whisperRecordingFailed
        }
    }

    func stopListening() async {
        audioRecorder?.stop()
        audioRecorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        guard let recordedFileURL else { return }
        self.recordedFileURL = nil

        do {
            let whisper = try await whisperPipeline()
            let results = try await whisper.transcribe(audioPath: recordedFileURL.path)
            let transcript = results
                .map(\.text)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !transcript.isEmpty else {
                throw VoiceAssistantError.whisperTranscriptionFailed
            }

            if let eventHandler {
                eventHandler(.init(transcript: transcript, isFinal: true))
            }
        } catch {
            let resolvedError = (error as? VoiceAssistantError) ?? VoiceAssistantError.whisperTranscriptionFailed
            if let errorHandler {
                errorHandler(resolvedError)
            }
        }
        self.errorHandler = nil
        self.eventHandler = nil
    }

    func speak(_ text: String) async {
        await speak(text, playbackObserver: { _ in })
    }

    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            playbackObserver(.finished)
            return
        }
        speechSynthesizer.stopSpeaking(at: .immediate)
        let utterance = makeConversationalUtterance(for: body)
        playbackObservers[ObjectIdentifier(utterance)] = playbackObserver
        speechSynthesizer.speak(utterance)
    }

    func stopSpeaking() async {
        speechSynthesizer.stopSpeaking(at: .immediate)
        if !speechSynthesizer.isSpeaking, !playbackObservers.isEmpty {
            notifyAllPlaybackObservers(.cancelled)
        }
    }

    private func notifyPlaybackObserver(for utterance: AVSpeechUtterance, result: VoicePlaybackResult) {
        let identifier = ObjectIdentifier(utterance)
        guard let playbackObserver = playbackObservers.removeValue(forKey: identifier) else { return }
        Task { @MainActor in
            playbackObserver(result)
        }
    }

    private func notifyAllPlaybackObservers(_ result: VoicePlaybackResult) {
        let observers = playbackObservers.values
        playbackObservers.removeAll()
        for playbackObserver in observers {
            Task { @MainActor in
                playbackObserver(result)
            }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func makeConversationalUtterance(for text: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.47
        utterance.pitchMultiplier = 1.05
        utterance.prefersAssistiveTechnologySettings = true
        utterance.voice = bestAvailableVoice()
        return utterance
    }

    private func bestAvailableVoice() -> AVSpeechSynthesisVoice? {
        let currentIdentifier = Locale.current.identifier
        let currentLanguageCode = Locale.current.language.languageCode?.identifier ?? "en"
        let voices = AVSpeechSynthesisVoice.speechVoices()

        return voices.first(where: { $0.language == currentIdentifier && $0.quality == .enhanced })
            ?? voices.first(where: { $0.language.hasPrefix(currentLanguageCode) && $0.quality == .enhanced })
            ?? AVSpeechSynthesisVoice(language: currentIdentifier)
            ?? AVSpeechSynthesisVoice(language: currentLanguageCode)
    }

    private func whisperPipeline() async throws -> WhisperKit {
        if let whisperKit {
            return whisperKit
        }

        let pipeline = try await WhisperKit(
            model: "tiny",
            verbose: false,
            load: true,
            download: true
        )
        whisperKit = pipeline
        return pipeline
    }
}

extension WhisperVoiceAssistant: @preconcurrency AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        notifyPlaybackObserver(for: utterance, result: .finished)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        notifyPlaybackObserver(for: utterance, result: .cancelled)
    }
}
