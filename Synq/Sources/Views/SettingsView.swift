import SwiftUI
import SynqKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: DownloadStore

    @State private var editingProfile: ServerProfile?
    @State private var showAddServer = false
    @State private var maxDownloadKBps = ""
    @State private var maxUploadKBps = ""
    @State private var isSavingLimits = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Synology NAS Servers") {
                    ForEach(store.profiles) { profile in
                        HStack {
                            Button {
                                Task { await store.selectProfile(profile.id) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .foregroundStyle(.primary)
                                    Text(profile.baseURLString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            if profile.id == store.activeProfile?.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                            }

                            Button("Edit") {
                                editingProfile = profile
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { store.profiles[$0].id }
                        Task {
                            for id in ids {
                                await store.deleteProfile(id)
                            }
                        }
                    }

                    Button {
                        showAddServer = true
                    } label: {
                        Label("Add Server", systemImage: "plus.circle")
                    }
                }

                if store.isConnected {
                    Section {
                        HStack {
                            Text("Max Download (KB/s)")
                            Spacer()
                            TextField("0 = Unlimited", text: $maxDownloadKBps)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        HStack {
                            Text("Max Upload (KB/s)")
                            Spacer()
                            TextField("0 = Unlimited", text: $maxUploadKBps)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        Button {
                            Task { await saveLimits() }
                        } label: {
                            if isSavingLimits {
                                ProgressView()
                            } else {
                                Text("Apply Speed Limits")
                            }
                        }
                        .disabled(isSavingLimits || store.stationConfig == nil)

                        if let statusMessage {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Download Station Speed Limits")
                    } footer: {
                        Text("Set to 0 for unlimited speed.")
                    }
                }

                Section("About Synq") {
                    if let version = store.stationInfo?.versionString {
                        LabeledContent("Download Station", value: version)
                    }
                    if let dest = store.stationConfig?.defaultDestination {
                        LabeledContent("Default Folder", value: dest)
                    }
                    LabeledContent("License", value: "MIT Open Source")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: store.connectionID) {
                isSavingLimits = false
                statusMessage = nil
                showCurrentLimits()
            }
            .onChange(of: store.stationConfig, initial: true) {
                showCurrentLimits()
            }
            .sheet(isPresented: $showAddServer) {
                ServerSetupSheet(store: store)
            }
            .sheet(item: $editingProfile) { profile in
                ServerSetupSheet(store: store, editingProfile: profile)
            }
        }
    }

    private func showCurrentLimits() {
        maxDownloadKBps = store.stationConfig?.btMaxDownload.map(String.init) ?? ""
        maxUploadKBps = store.stationConfig?.btMaxUpload.map(String.init) ?? ""
    }

    private func saveLimits() async {
        let connectionID = store.connectionID
        isSavingLimits = true
        statusMessage = nil
        defer {
            if connectionID == store.connectionID { isSavingLimits = false }
        }

        let dl = Int(maxDownloadKBps) ?? 0
        let ul = Int(maxUploadKBps) ?? 0
        do {
            try await store.updateSpeedLimits(maxDownloadKBps: dl, maxUploadKBps: ul)
            guard connectionID == store.connectionID else { return }
            statusMessage = "Speed limits updated."
        } catch {
            guard connectionID == store.connectionID else { return }
            statusMessage = error.localizedDescription
        }
    }
}
