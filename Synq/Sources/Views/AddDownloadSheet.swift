import SwiftUI
import SynqKit
import UniformTypeIdentifiers

struct AddDownloadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: DownloadStore

    @State private var mode: InputMode = .url
    @State private var uriText = ""
    @State private var destination: RemoteFolder?
    @State private var showFolderPicker = false
    @State private var selectedFileURL: URL?
    @State private var showFileImporter = false
    @State private var isSubmitting = false
    @State private var submitTask: Task<Void, Never>?
    @State private var errorMessage: String?

    private enum InputMode: String, CaseIterable, Identifiable {
        case url = "URL / Magnet"
        case file = "Torrent / NZB File"

        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Source", selection: $mode) {
                        ForEach(InputMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if mode == .url {
                    Section("Download Link") {
                        TextField("magnet:?xt=… or https://…", text: $uriText, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        Button {
                            if let clipboard = UIPasteboard.general.string {
                                uriText = clipboard.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        } label: {
                            Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                        }
                    }
                } else {
                    Section("File") {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label(
                                selectedFileURL?.lastPathComponent ?? "Choose .torrent or .nzb File",
                                systemImage: "doc.badge.plus"
                            )
                        }
                    }
                }

                Section("Destination") {
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label(destinationTitle, systemImage: "folder")
                    }
                    if destination != nil {
                        Button("Use Default Folder") { destination = nil }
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
            .navigationTitle("Add Download")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submitTask = Task { await submit() }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("Add")
                        }
                    }
                    .disabled(!canSubmit || isSubmitting)
                }
            }
            .onDisappear { submitTask?.cancel() }
            .onChange(of: store.connectionID) {
                destination = nil
                showFolderPicker = false
            }
            .sheet(isPresented: $showFolderPicker) {
                FolderPickerSheet(store: store) { destination = $0 }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    selectedFileURL = urls.first
                    errorMessage = nil
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private var destinationTitle: String {
        if let destination { return destination.downloadDestination }
        guard let defaultFolder = store.stationConfig?.defaultDestination, !defaultFolder.isEmpty else {
            return "Default Folder"
        }
        return "Default Folder (\(defaultFolder))"
    }

    private var allowedTypes: [UTType] {
        var types: [UTType] = [.data, .item]
        if let torrent = UTType(filenameExtension: "torrent") {
            types.insert(torrent, at: 0)
        }
        if let nzb = UTType(filenameExtension: "nzb") {
            types.insert(nzb, at: 0)
        }
        return types
    }

    private var canSubmit: Bool {
        switch mode {
        case .url:
            !uriText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .file:
            selectedFileURL != nil
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let destParam = destination?.downloadDestination

        do {
            switch mode {
            case .url:
                try await store.createTask(uri: uriText, destination: destParam)
            case .file:
                guard let selectedFileURL else { return }
                try await store.createTask(fileURL: selectedFileURL, destination: destParam)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
