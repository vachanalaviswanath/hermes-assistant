import Foundation
import Security
import SwiftUI

enum RelaySecretKey: String {
    case relayBearerToken
    case speechGatewayBearerToken
}

enum RelayKeychainStore {
    private static let service = "ai.hermes.assistant"

    static func load(_ key: RelaySecretKey) -> String {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    static func save(_ value: String, for key: RelaySecretKey) {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            delete(key)
            return
        }

        let query = baseQuery(for: key)
        let attributes = [kSecValueData as String: Data(normalized.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var createQuery = query
            createQuery[kSecValueData as String] = Data(normalized.utf8)
            createQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(createQuery as CFDictionary, nil)
        }
    }

    static func delete(_ key: RelaySecretKey) {
        SecItemDelete(baseQuery(for: key) as CFDictionary)
    }

    static func clearAllForTests() {
        delete(.relayBearerToken)
        delete(.speechGatewayBearerToken)
    }

    private static func baseQuery(for key: RelaySecretKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }
}

enum VoiceInputBackend: String, CaseIterable, Identifiable {
    case native
    case whisper

    var id: String { rawValue }

    var title: String {
        switch self {
        case .native: return "Native iOS"
        case .whisper: return "Whisper"
        }
    }

    var settingsDescription: String {
        switch self {
        case .native:
            return "Use on-device iOS speech recognition for fast local capture and native reply playback."
        case .whisper:
            return "Record locally, then run an on-device Whisper transcription pass before Hermes receives the text turn."
        }
    }

    var transcriptSource: VoiceTranscriptSource {
        switch self {
        case .native:
            return .localNative
        case .whisper:
            return .localWhisper
        }
    }
}

enum SpeechPrimaryPath: String, CaseIterable, Identifiable {
    case localDevice
    case unifiedGateway

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localDevice:
            return "Local Device"
        case .unifiedGateway:
            return "Unified Gateway"
        }
    }

    var settingsDescription: String {
        switch self {
        case .localDevice:
            return "Keep speech capture and playback on the iPhone using the selected local backend."
        case .unifiedGateway:
            return "Make the Mac-hosted Unified Speech Gateway the primary route, while keeping the current text path and local voice backend available as fallback during rollout."
        }
    }
}

enum VoiceSessionRoute: Equatable {
    case localDevice(VoiceInputBackend)
    case unifiedGateway

    var isUnifiedGateway: Bool {
        if case .unifiedGateway = self {
            return true
        }
        return false
    }

    var label: String {
        switch self {
        case .localDevice(let backend):
            return backend.title
        case .unifiedGateway:
            return "Unified Gateway"
        }
    }
}

enum VoiceTranscriptSource: String, Equatable {
    case localNative = "local_native"
    case localWhisper = "local_whisper"
    case gatewayFast = "fast_stt"
    case gatewayRefined = "refined_stt"
}

struct UnifiedSpeechGatewaySettings: Equatable {
    let baseURL: String
    let bearerToken: String
    let holdToTalkEnabled: Bool
    let debugVAD: Bool

    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum VoiceInteractionMode: String, CaseIterable, Identifiable {
    case conversation
    case dictate
    case command

    var id: String { rawValue }

    var title: String {
        switch self {
        case .conversation: return "Conversation"
        case .dictate: return "Quick Dictate"
        case .command: return "Command Draft"
        }
    }

    var shortTitle: String {
        switch self {
        case .conversation: return "Conversation"
        case .dictate: return "Dictate"
        case .command: return "Command"
        }
    }

    var systemImage: String {
        switch self {
        case .conversation: return "waveform"
        case .dictate: return "mic.fill"
        case .command: return "square.and.pencil"
        }
    }

    var settingsDescription: String {
        switch self {
        case .conversation:
            return "Conversation mode keeps a foreground voice session active so Hermes can listen again after it replies."
        case .dictate:
            return "Quick Dictate captures one voice turn and stops. Use Conversation mode when you want Hermes to keep listening between spoken turns."
        case .command:
            return "Command Draft captures one voice turn and keeps it in the composer so you can edit or send it after Hermes transcribes it."
        }
    }
}

@MainActor
final class RelaySettings: ObservableObject {
    static let voiceInputBackendKey = "voiceInputBackend"
    static let voiceInteractionModeKey = "voiceInteractionMode"
    static let speechPrimaryPathKey = "speechPrimaryPath"
    static let speechGatewayBaseURLKey = "speechGatewayBaseURL"
    static let speechGatewayBearerTokenKey = "speechGatewayBearerToken"
    static let speechGatewayHoldToTalkEnabledKey = "speechGatewayHoldToTalkEnabled"
    static let speechGatewayDebugVADKey = "speechGatewayDebugVAD"
    static let speechPrimaryPathUnifiedGatewayMigrationKey = "speechPrimaryPathUnifiedGatewayMigrationV1"

    @AppStorage("relayBaseURL") var relayBaseURL: String = HermesEnvironment.defaultRelayBaseURL
    @AppStorage("assistantBridgeBaseURL") private var assistantBridgeBaseURLStorage: String = ""
    @Published private var relayBearerTokenStorage: String = ""
    @AppStorage("conversationName") var conversationName: String = "ios-app-hermes"
    @AppStorage("responseMode") var responseMode: String = "auto"
    @AppStorage("mirrorToTelegram") var mirrorToTelegram: Bool = false
    @AppStorage("autoSpeakReplies") var autoSpeakReplies: Bool = true
    @AppStorage("autoSendVoiceAfterDictation") var autoSendVoiceAfterDictation: Bool = true
    @AppStorage("voiceInputBackend") var voiceInputBackend: String = VoiceInputBackend.native.rawValue
    @AppStorage("voiceInteractionMode") var voiceInteractionMode: String = VoiceInteractionMode.conversation.rawValue
    @AppStorage("speechPrimaryPath") var speechPrimaryPath: String = SpeechPrimaryPath.unifiedGateway.rawValue
    @AppStorage("speechGatewayBaseURL") var speechGatewayBaseURL: String = ""
    @Published private var speechGatewayBearerTokenStorage: String = ""
    @AppStorage("speechGatewayHoldToTalkEnabled") var speechGatewayHoldToTalkEnabled: Bool = true
    @AppStorage("speechGatewayDebugVAD") var speechGatewayDebugVAD: Bool = false

    init() {
        relayBearerTokenStorage = RelayKeychainStore.load(.relayBearerToken)
        speechGatewayBearerTokenStorage = RelayKeychainStore.load(.speechGatewayBearerToken)
        migrateStoredConnectionSettingsIfNeeded()
    }

    var relayBearerToken: String {
        get { relayBearerTokenStorage }
        set {
            let normalized = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard relayBearerTokenStorage != normalized else { return }
            relayBearerTokenStorage = normalized
            RelayKeychainStore.save(normalized, for: .relayBearerToken)
        }
    }

    var speechGatewayBearerToken: String {
        get { speechGatewayBearerTokenStorage }
        set {
            let normalized = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard speechGatewayBearerTokenStorage != normalized else { return }
            speechGatewayBearerTokenStorage = normalized
            RelayKeychainStore.save(normalized, for: .speechGatewayBearerToken)
        }
    }

    var relayURLLooksLocalhost: Bool {
        HermesEnvironment.isLoopbackBaseURL(relayBaseURL)
    }

    var assistantBridgeBaseURL: String {
        get {
            let trimmedOverride = assistantBridgeBaseURLStorage.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedOverride.isEmpty ? relayBaseURL : trimmedOverride
        }
        set {
            assistantBridgeBaseURLStorage = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var assistantBridgeURLLooksLocalhost: Bool {
        HermesEnvironment.isLoopbackBaseURL(assistantBridgeBaseURL)
    }

    var selectedVoiceInputBackend: VoiceInputBackend {
        get { VoiceInputBackend(rawValue: voiceInputBackend) ?? .native }
        set { voiceInputBackend = newValue.rawValue }
    }

    var selectedVoiceInteractionMode: VoiceInteractionMode {
        get { VoiceInteractionMode(rawValue: voiceInteractionMode) ?? .conversation }
        set { voiceInteractionMode = newValue.rawValue }
    }

    var selectedSpeechPrimaryPath: SpeechPrimaryPath {
        get { SpeechPrimaryPath(rawValue: speechPrimaryPath) ?? .localDevice }
        set { speechPrimaryPath = newValue.rawValue }
    }

    var selectedVoiceSessionRoute: VoiceSessionRoute {
        switch selectedSpeechPrimaryPath {
        case .unifiedGateway:
            return .unifiedGateway
        case .localDevice:
            return .localDevice(selectedVoiceInputBackend)
        }
    }

    var unifiedSpeechGatewaySettings: UnifiedSpeechGatewaySettings {
        let trimmedGatewayURL = speechGatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return UnifiedSpeechGatewaySettings(
            baseURL: trimmedGatewayURL.isEmpty ? relayBaseURL : trimmedGatewayURL,
            bearerToken: speechGatewayBearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            holdToTalkEnabled: speechGatewayHoldToTalkEnabled,
            debugVAD: speechGatewayDebugVAD
        )
    }

    func applyEndpoint(_ endpoint: RelayEndpoint) {
        relayBaseURL = endpoint.url
        assistantBridgeBaseURL = endpoint.url
    }

    private func migrateStoredConnectionSettingsIfNeeded() {
        let defaults = UserDefaults.standard

        if let legacyRelayToken = defaults.string(forKey: "relayBearerToken"),
           !legacyRelayToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           relayBearerTokenStorage.isEmpty {
            relayBearerToken = legacyRelayToken
            defaults.removeObject(forKey: "relayBearerToken")
        }

        if let legacySpeechGatewayToken = defaults.string(forKey: Self.speechGatewayBearerTokenKey),
           !legacySpeechGatewayToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           speechGatewayBearerTokenStorage.isEmpty {
            speechGatewayBearerToken = legacySpeechGatewayToken
            defaults.removeObject(forKey: Self.speechGatewayBearerTokenKey)
        }

        if let migratedBaseURL = HermesEnvironment.migratedMobileGatewayBaseURL(from: relayBaseURL),
           migratedBaseURL != relayBaseURL {
            relayBaseURL = migratedBaseURL
        }

        if let migratedAssistantBridgeBaseURL = HermesEnvironment.migratedAssistantBridgeBaseURL(
            from: assistantBridgeBaseURLStorage,
            relayBaseURL: relayBaseURL
        ),
           migratedAssistantBridgeBaseURL != assistantBridgeBaseURLStorage {
            assistantBridgeBaseURL = migratedAssistantBridgeBaseURL
        }

        let trimmedGatewayBaseURL = speechGatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedGatewayBaseURL.isEmpty,
           let migratedGatewayBaseURL = HermesEnvironment.migratedMobileGatewayBaseURL(from: trimmedGatewayBaseURL),
           migratedGatewayBaseURL != speechGatewayBaseURL {
            speechGatewayBaseURL = migratedGatewayBaseURL
        }

        if defaults.object(forKey: Self.speechPrimaryPathKey) == nil {
            speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        }
        if defaults.bool(forKey: Self.speechPrimaryPathUnifiedGatewayMigrationKey) == false {
            speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
            defaults.set(true, forKey: Self.speechPrimaryPathUnifiedGatewayMigrationKey)
        }

        if speechGatewayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            speechGatewayBaseURL = relayBaseURL
        }
    }

    static func clearStoredSecretsForTests() {
        RelayKeychainStore.clearAllForTests()
    }
}
