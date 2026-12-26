import Foundation

public struct ServerProfile: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var baseURLString: String
    public var username: String
    public var pollingIntervalSeconds: TimeInterval
    /// SHA-256 fingerprint of a certificate the user accepted although the system does not trust it.
    public var trustedCertificateFingerprint: String?

    public init(
        id: UUID = UUID(),
        name: String,
        baseURLString: String,
        username: String,
        pollingIntervalSeconds: TimeInterval = 5.0,
        trustedCertificateFingerprint: String? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.username = username
        self.pollingIntervalSeconds = pollingIntervalSeconds
        self.trustedCertificateFingerprint = trustedCertificateFingerprint
    }

    public var normalizedBaseURL: URL? {
        var trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }
}

public enum SynologyError: LocalizedError, Equatable, Sendable {
    case invalidServerURL
    case missingCredentials
    case notAuthenticated
    case networkError(String)
    case untrustedCertificate(host: String, fingerprint: String)
    case invalidResponse
    case decodingError(String)
    case apiError(code: Int, context: String)
    case folderError(code: Int)
    case partialTaskFailure(failedIDs: [String], code: Int)

    public var isSessionExpired: Bool {
        if case let .apiError(code, _) = self {
            return code == 105 || code == 106 || code == 107 || code == 119
        }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "The server URL is invalid. Use a valid http:// or https:// address."
        case .missingCredentials:
            return "No password found in Keychain for this server."
        case .notAuthenticated:
            return "Not signed in to the Synology NAS."
        case .networkError(let message):
            return "Network error: \(message)"
        case .untrustedCertificate(let host, _):
            return "The certificate of \(host) is not trusted or has changed. Edit this server and connect again to review it."
        case .invalidResponse:
            return "The server did not answer like a Synology NAS. Check the address and port (usually 5001 for https, 5000 for http)."
        case .decodingError(let message):
            return "Failed to parse server response: \(message)"
        case .apiError(let code, let context):
            return "\(Self.describe(code: code)) (\(context), code \(code))"
        case .folderError(let code):
            switch code {
            case 407: return "You don't have permission to open this folder."
            case 408: return "This folder no longer exists."
            default: return "The folder could not be opened (code \(code))."
            }
        case .partialTaskFailure(let failedIDs, let code):
            return "Action failed for \(failedIDs.count) task(s) (code \(code))."
        }
    }

    public static func describe(code: Int) -> String {
        switch code {
        case 100: "Unknown error"
        case 101: "Invalid parameter"
        case 102: "Requested API does not exist"
        case 103: "Requested method does not exist"
        case 104: "Requested version does not support this functionality"
        case 105: "Session lacks permission"
        case 106: "Session timeout"
        case 107: "Session interrupted by duplicate login"
        case 119: "Invalid session ID"
        case 400: "Invalid username or password"
        case 401: "Account disabled"
        case 402: "Permission denied"
        case 403: "Two-factor authentication required"
        case 404: "Failed to authenticate two-factor code"
        case 406: "Enforce two-factor authentication"
        case 407: "Blocked IP address"
        case 408: "Password expired"
        case 500...599: "Download Station task error"
        default: "Synology API error"
        }
    }
}
