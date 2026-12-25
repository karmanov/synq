import SwiftUI
import SynqKit

struct ServerSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: DownloadStore
    let editingProfile: ServerProfile?

    @State private var name: String
    @State private var baseURLString: String
    @State private var username: String
    @State private var password: String
    @State private var pollingInterval: Double

    @State private var isTesting = false
    @State private var connectTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var trustedCertificate: TrustedCertificate?
    @State private var untrustedCertificate: UntrustedCertificate?

    /// The user's confirmation counts only for the address it was given for.
    private struct TrustedCertificate {
        let address: URL?
        let fingerprint: String
    }

    private struct UntrustedCertificate {
        let address: URL?
        let host: String
        let fingerprint: String
        let previousFingerprint: String?
    }

    init(store: DownloadStore, editingProfile: ServerProfile? = nil) {
        self.store = store
        self.editingProfile = editingProfile
        _name = State(initialValue: editingProfile?.name ?? "Synology NAS")
        _baseURLString = State(initialValue: editingProfile?.baseURLString ?? "https://")
        _username = State(initialValue: editingProfile?.username ?? "")
        _password = State(initialValue: editingProfile.map { store.existingPassword(for: $0.id) } ?? "")
        _pollingInterval = State(initialValue: editingProfile?.pollingIntervalSeconds ?? 5.0)
        _trustedCertificate = State(initialValue: editingProfile.flatMap { profile in
            profile.trustedCertificateFingerprint.map {
                TrustedCertificate(address: profile.normalizedBaseURL, fingerprint: $0)
            }
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Display Name", text: $name)
                    TextField("URL (e.g. https://nas.local:5001)", text: $baseURLString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                Section {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                } header: {
                    Text("Credentials")
                } footer: {
                    Text("Your password is stored securely in the iOS Keychain on this device and never leaves your network.")
                }

                Section("Refresh Interval") {
                    Picker("Poll Every", selection: $pollingInterval) {
                        Text("3 seconds").tag(3.0)
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                        Text("30 seconds").tag(30.0)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                }
            }
            .disabled(isTesting)
            .navigationTitle(editingProfile == nil ? "Connect to NAS" : "Edit Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !store.profiles.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            connectTask?.cancel()
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        connectTask = Task { await saveAndConnect() }
                    } label: {
                        if isTesting {
                            ProgressView()
                        } else {
                            Text("Connect")
                        }
                    }
                    .disabled(!isFormValid || isTesting)
                }
            }
            .interactiveDismissDisabled(isTesting)
            .onDisappear { connectTask?.cancel() }
            .alert(
                untrustedCertificate?.previousFingerprint == nil ? "Trust This Certificate?" : "Certificate Changed",
                isPresented: Binding(
                    get: { untrustedCertificate != nil },
                    set: { if !$0 { untrustedCertificate = nil } }
                ),
                presenting: untrustedCertificate
            ) { certificate in
                Button("Trust and Connect", role: certificate.previousFingerprint == nil ? nil : .destructive) {
                    trustedCertificate = TrustedCertificate(
                        address: certificate.address,
                        fingerprint: certificate.fingerprint
                    )
                    connectTask = Task { await saveAndConnect() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { certificate in
                Text(trustMessage(for: certificate))
            }
        }
    }

    private var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !password.isEmpty
    }

    private func trustMessage(for certificate: UntrustedCertificate) -> String {
        if let previous = certificate.previousFingerprint {
            return """
            \(certificate.host) no longer uses the certificate you trusted. The NAS may have renewed it, or someone may be \
            intercepting the connection. If you did not expect this, cancel. If you continue, your password is sent to this server.

            New SHA-256 fingerprint:
            \(certificate.fingerprint)

            Trusted before:
            \(previous)
            """
        }
        return """
        The identity of \(certificate.host) can't be verified. This is normal for a NAS that uses its built-in certificate. \
        Continue only on your home network, or if this fingerprint matches the one a browser shows for your NAS.

        SHA-256 fingerprint:
        \(certificate.fingerprint)
        """
    }

    private func saveAndConnect() async {
        isTesting = true
        errorMessage = nil
        defer { isTesting = false }

        var profile = ServerProfile(
            id: editingProfile?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURLString: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            pollingIntervalSeconds: pollingInterval
        )
        if let trustedCertificate, trustedCertificate.address == profile.normalizedBaseURL {
            profile.trustedCertificateFingerprint = trustedCertificate.fingerprint
        }

        do {
            try await store.saveProfile(profile, password: password)
            dismiss()
        } catch let SynologyError.untrustedCertificate(host, fingerprint) {
            untrustedCertificate = UntrustedCertificate(
                address: profile.normalizedBaseURL,
                host: host,
                fingerprint: fingerprint,
                previousFingerprint: profile.trustedCertificateFingerprint
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
