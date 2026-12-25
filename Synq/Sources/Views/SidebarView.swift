import SwiftUI
import SynqKit

struct SidebarView: View {
    @Bindable var store: DownloadStore
    let onOpenSettings: () -> Void
    let onOpenAddServer: () -> Void

    var body: some View {
        List(selection: Binding<TaskFilter?>(
            get: { store.selectedFilter },
            set: { if let newValue = $0 { store.selectedFilter = newValue } }
        )) {
            Section("Downloads") {
                ForEach(TaskFilter.allCases) { filter in
                    NavigationLink(value: filter) {
                        Label {
                            HStack {
                                Text(filter.title)
                                Spacer()
                                Text("\(store.count(for: filter))")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        } icon: {
                            Image(systemName: filter.systemImage)
                        }
                    }
                }
            }

            Section("Transfer Stats") {
                LabeledContent {
                    Text(SynqFormatters.speed(store.statistics.speedDownload))
                        .monospacedDigit()
                        .foregroundStyle(.blue)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }

                LabeledContent {
                    Text(SynqFormatters.speed(store.statistics.speedUpload))
                        .monospacedDigit()
                        .foregroundStyle(.green)
                } label: {
                    Label("Upload", systemImage: "arrow.up.circle")
                }

                if let version = store.stationInfo?.versionString {
                    LabeledContent("Station", value: version)
                }
            }

            Section("Servers") {
                ForEach(store.profiles) { profile in
                    Button {
                        Task { await store.selectProfile(profile.id) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .foregroundStyle(.primary)
                                Text(profile.baseURLString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if profile.id == store.activeProfile?.id {
                                Image(systemName: store.isConnected ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .foregroundStyle(store.isConnected ? .green : .orange)
                            }
                        }
                    }
                }

                Button {
                    onOpenAddServer()
                } label: {
                    Label("Add NAS Server", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Synq")
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    onOpenSettings()
                } label: {
                    Label("Settings", systemImage: "gear")
                }
            }
        }
    }
}
