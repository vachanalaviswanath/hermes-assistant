import Foundation

enum HermesEnvironment {
    static let macHostname = "MacBook-Pro.local"
    static let relayPort = 8756
    static let assistantBridgePort = 8766
    static let legacyRelayPort = 8642

    // These are the current known reachable Hermes mobile gateway endpoints for this Mac.
    // Rebuild/update if the Mac's LAN or Tailscale address changes.
    static let recommendedRelayURLs: [RelayEndpoint] = [
        RelayEndpoint(label: "This Mac via Tailscale", url: "http://100.84.18.99:8756", kind: .tailscale),
        RelayEndpoint(label: "This Mac via Wi-Fi", url: "http://\(macHostname):8756", kind: .localNetwork),
        RelayEndpoint(label: "Simulator only (localhost)", url: "http://127.0.0.1:8756", kind: .localhost),
    ]
    static let legacyLocalNetworkHosts: Set<String> = ["10.0.0.15"]

    static var defaultRelayBaseURL: String {
#if targetEnvironment(simulator)
        localhostRelayURL?.url ?? preferredDeviceRelayURL?.url ?? "http://127.0.0.1:8756"
#else
        preferredDeviceRelayURL?.url ?? localhostRelayURL?.url ?? "http://127.0.0.1:8756"
#endif
    }

    static var defaultAssistantBridgeBaseURL: String { defaultRelayBaseURL }

    static var preferredDeviceRelayURL: RelayEndpoint? {
        localNetworkRelayURL ?? recommendedRelayURLs.first(where: { $0.kind != .localhost })
    }

    static var localhostRelayURL: RelayEndpoint? {
        recommendedRelayURLs.first(where: { $0.kind == .localhost })
    }

    static var localNetworkRelayURL: RelayEndpoint? {
        recommendedRelayURLs.first(where: { $0.kind == .localNetwork })
    }

    static func isLoopbackBaseURL(_ rawValue: String) -> Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: candidate),
              let host = components.host?.lowercased()
        else {
            return false
        }

        return isLoopbackHost(host)
    }

    static func migratedMobileGatewayBaseURL(from rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return defaultRelayBaseURL
        }

        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard var components = URLComponents(string: candidate),
              let host = components.host?.lowercased()
        else {
            return nil
        }

#if !targetEnvironment(simulator)
        if isLoopbackHost(host), let preferredDeviceRelayURL, preferredDeviceRelayURL.url != trimmed {
            return preferredDeviceRelayURL.url
        }
#endif

        if legacyLocalNetworkHosts.contains(host), let localNetworkRelayURL, localNetworkRelayURL.url != trimmed {
            return localNetworkRelayURL.url
        }

        var didChange = candidate != trimmed

        if components.port == legacyRelayPort {
            components.port = relayPort
            didChange = true
        }

        let normalizedPath = components.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        if shouldStripKnownEndpointPath(normalizedPath) || (components.port == relayPort && normalizedPath == "health") {
            components.path = ""
            if components.query != nil {
                components.query = nil
            }
            if components.fragment != nil {
                components.fragment = nil
            }
            didChange = true
        } else if components.port == relayPort || components.port == legacyRelayPort {
            if components.query != nil {
                components.query = nil
                didChange = true
            }
            if components.fragment != nil {
                components.fragment = nil
                didChange = true
            }
        }

        guard didChange else {
            return nil
        }

        return components.string
    }

    static func bridgeBaseURL(forRelayBaseURL rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard var components = URLComponents(string: candidate),
              components.host != nil
        else {
            return nil
        }

        components.port = assistantBridgePort
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.string
    }

    static func migratedAssistantBridgeBaseURL(from rawValue: String, relayBaseURL: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let relayDerivedURL = relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            return relayDerivedURL.isEmpty ? defaultAssistantBridgeBaseURL : relayDerivedURL
        }

        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard var components = URLComponents(string: candidate),
              let host = components.host?.lowercased()
        else {
            return nil
        }

        if isLoopbackHost(host), !relayDerivedURL.isEmpty, relayDerivedURL != trimmed {
            return relayDerivedURL
        }

        var didChange = candidate != trimmed

        if components.port == assistantBridgePort {
            components.port = relayPort
            didChange = true
        }

        let normalizedPath = components.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        if shouldStripKnownEndpointPath(normalizedPath)
            || normalizedPath == "assistant/ws"
            || normalizedPath == "assistant/sessions"
            || normalizedPath == "assistant/session-binding"
        {
            components.path = ""
            if components.query != nil {
                components.query = nil
            }
            if components.fragment != nil {
                components.fragment = nil
            }
            didChange = true
        } else if components.port == relayPort {
            if components.query != nil {
                components.query = nil
                didChange = true
            }
            if components.fragment != nil {
                components.fragment = nil
                didChange = true
            }
        }

        guard didChange else {
            return nil
        }

        if let normalized = components.string,
           normalized == relayDerivedURL {
            return normalized
        }

        return components.string
    }

    private static func shouldStripKnownEndpointPath(_ normalizedPath: String) -> Bool {
        guard !normalizedPath.isEmpty else {
            return false
        }

        switch normalizedPath {
        case "shortcut",
             "shortcut/status",
             "dashboard/summary",
             "dashboard/sessions",
             "dashboard/session",
             "dashboard/memory",
             "dashboard/jobs",
             "gateway/mobile/runs",
             "v1/responses",
             "v1/runs",
             "api/jobs",
             "health":
            return true
        default:
            return normalizedPath.hasPrefix("dashboard/session/")
                || normalizedPath.hasPrefix("v1/runs/")
                || normalizedPath.hasPrefix("gateway/mobile/runs/")
        }
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "::1"
    }
}

enum RelayEndpointKind: String {
    case tailscale
    case localNetwork
    case localhost
}

struct RelayEndpoint: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let url: String
    let kind: RelayEndpointKind
}
