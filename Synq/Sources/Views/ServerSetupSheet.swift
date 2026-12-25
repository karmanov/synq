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

    init(store: DownloadStore, editingProfile: ServerProfile? = nil) {
        self.store = store
        self.editingProfile = editingProfile
        _name = State(initialValue: editingProfile?.name ?? "Synology NAS")
        _baseURLString = State(initialValue: editingProfile?.baseURLString ?? "https://")
        _username = State(initialValue: editingProfile?.username ?? "")
        _password = State(initialValue: editingProfile.map { store.existingPassword(for: $0.id) } ?? "")
        _pollingInterval = State(initialValue: editingProfile?.pollingIntervalSeconds ?? 5.0)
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
        }
    }

    private var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !password.isEmpty
    }

    private func saveAndConnect() async {
        isTesting = true
        errorMessage = nil
        defer { isTesting = false }

        let profile = ServerProfile(
            id: editingProfile?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURLString: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            pollingIntervalSeconds: pollingInterval
        )

        do {
            try await store.saveProfile(profile, password: password)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
