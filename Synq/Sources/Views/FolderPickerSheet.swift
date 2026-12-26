import SwiftUI
import SynqKit

/// Browses the folders on the NAS, starting with its shared folders.
struct FolderPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: DownloadStore
    let onSelect: (RemoteFolder) -> Void

    var body: some View {
        NavigationStack {
            FolderList(store: store, folder: nil, onSelect: select)
                .navigationTitle("Shared Folders")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .navigationDestination(for: RemoteFolder.self) { folder in
                    FolderList(store: store, folder: folder, onSelect: select)
                        .navigationTitle(folder.name)
                }
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func select(_ folder: RemoteFolder) {
        onSelect(folder)
        dismiss()
    }
}

private struct FolderList: View {
    let store: DownloadStore
    let folder: RemoteFolder?
    let onSelect: (RemoteFolder) -> Void

    @State private var folders: [RemoteFolder]?
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        List(folders ?? []) { folder in
            NavigationLink(value: folder) {
                Label(folder.name, systemImage: "folder")
            }
        }
        .overlay {
            if let errorMessage {
                ContentUnavailableView {
                    Label("Can't Load Folders", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") { attempt += 1 }
                }
            } else if folders == nil {
                ProgressView()
            } else if folders?.isEmpty == true {
                ContentUnavailableView(folder == nil ? "No Shared Folders" : "No Subfolders", systemImage: "folder")
            }
        }
        .toolbar {
            if let folder {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Select") { onSelect(folder) }
                        .disabled(folders == nil)
                }
            }
        }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        // The task also runs when the user navigates back to this list.
        guard folders == nil else { return }
        errorMessage = nil
        do {
            folders = try await store.folders(in: folder)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}
