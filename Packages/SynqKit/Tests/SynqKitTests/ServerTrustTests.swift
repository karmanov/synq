import Foundation
import Security
import Testing
@testable import SynqKit

@Suite("Server certificate trust")
struct ServerTrustTests {
    /// A self-signed certificate for "synology", made for this test. The fingerprint comes from `openssl x509 -fingerprint -sha256`.
    private static let certificate = """
        MIIBWjCCAQCgAwIBAgIUG++N5C8vtp9H98c26dKRQOrUhG4wCgYIKoZIzj0EAwIwEzERMA8GA1UEAwwIc3lub2xvZ3kwHhcNMjYx
        MjI1MjEyMjUxWhcNMzYxMjIyMjEyMjUxWjATMREwDwYDVQQDDAhzeW5vbG9neTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABAtg
        4lYv/Mx1Khm0iDm7jGMqYxyE7m8Qj4uyY02dVMQJNbY/K4oC2/MP1lhZ9+PG/t0lJZ9NCZs7xAbzQFpeLh2jMjAwMB0GA1UdDgQW
        BBRsCz/AjuCCaMv9kQi7NbkcZH6WQjAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0gAMEUCIQDPK1pmiXFgQg6i7TdE6JRW
        E8VCP5ltgvV79jteSnVY7AIgM9aFUo2nZWahwJHkD+HOW7uYCPX45hGSAQreCWx0Z6g=
        """
    private static let fingerprint = "1F:21:15:96:F7:6D:69:0B:1D:6F:31:E9:53:81:41:B7:C7:84:B5:EA:F4:61:23:CB:20:28:97:74:45:9F:19:AC"

    @Test("Rejects an unconfirmed certificate and reports its fingerprint")
    func unconfirmedCertificate() throws {
        let delegate = ServerTrustDelegate(trustedFingerprint: nil)

        #expect(!delegate.accepts(try makeTrust(), host: "192.0.2.1"))
        #expect(delegate.rejectionError == .untrustedCertificate(host: "192.0.2.1", fingerprint: Self.fingerprint))
    }

    @Test("Accepts the confirmed certificate")
    func confirmedCertificate() throws {
        let delegate = ServerTrustDelegate(trustedFingerprint: Self.fingerprint)

        #expect(delegate.accepts(try makeTrust(), host: "192.0.2.1"))
        #expect(delegate.rejectionError == nil)
    }

    @Test("Rejects a certificate other than the confirmed one")
    func changedCertificate() throws {
        let delegate = ServerTrustDelegate(trustedFingerprint: "00:11:22")

        #expect(!delegate.accepts(try makeTrust(), host: "192.0.2.1"))
        #expect(delegate.rejectionError == .untrustedCertificate(host: "192.0.2.1", fingerprint: Self.fingerprint))
    }

    @Test("Loads profiles saved before certificates could be trusted")
    func olderProfile() throws {
        let json = #"{"id":"6F0E4D5C-1111-2222-3333-444455556666","name":"NAS","baseURLString":"https://nas.local:5001","username":"u","pollingIntervalSeconds":5}"#
        let profile = try JSONDecoder().decode(ServerProfile.self, from: Data(json.utf8))

        #expect(profile.trustedCertificateFingerprint == nil)
    }

    private func makeTrust() throws -> SecTrust {
        let data = try #require(Data(base64Encoded: Self.certificate, options: .ignoreUnknownCharacters))
        let certificate = try #require(SecCertificateCreateWithData(nil, data as CFData))
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, "192.0.2.1" as CFString), &trust)
        return try #require(trust)
    }
}
