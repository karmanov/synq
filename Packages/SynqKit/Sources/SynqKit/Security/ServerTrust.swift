import CryptoKit
import Foundation
import Security
import Synchronization

/// Decides whether to accept a server's certificate for one request.
/// Besides certificates the system trusts, it accepts only the exact one the user confirmed for this server,
/// because a NAS usually has a self-signed certificate that does not match its address.
final class ServerTrustDelegate: NSObject, URLSessionTaskDelegate {
    private let trustedFingerprint: String?
    private let rejection = Mutex<SynologyError?>(nil)

    init(trustedFingerprint: String?) {
        self.trustedFingerprint = trustedFingerprint
    }

    /// Set when the request failed because its certificate was not accepted.
    var rejectionError: SynologyError? { rejection.withLock { $0 } }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let trust = challenge.protectionSpace.serverTrust,
              accepts(trust, host: challenge.protectionSpace.host) else {
            return (.performDefaultHandling, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }

    func accepts(_ trust: SecTrust, host: String) -> Bool {
        if SecTrustEvaluateWithError(trust, nil) { return true }
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let certificate = chain.first else { return false }

        let fingerprint = Self.fingerprint(of: certificate)
        if fingerprint == trustedFingerprint { return true }
        rejection.withLock { $0 = .untrustedCertificate(host: host, fingerprint: fingerprint) }
        return false
    }

    /// The SHA-256 fingerprint in the format that browsers show, such as "AB:CD:EF".
    static func fingerprint(of certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02X", $0) }
            .joined(separator: ":")
    }
}
