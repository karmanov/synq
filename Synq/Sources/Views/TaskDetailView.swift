import SwiftUI
import SynqKit

struct TaskDetailView: View {
    @Bindable var store: DownloadStore
    let task: DownloadTask

    @State private var showDeleteConfirm = false
    @State private var selectedSection: DetailSection = .overview

    private enum DetailSection: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case files = "Files"
        case trackers = "Trackers"
        case peers = "Peers"

        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(task.title)
                        .font(.title3.weight(.semibold))

                    ProgressView(value: task.progress)

                    HStack {
                        Label(task.status.displayName, systemImage: "info.circle")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(SynqFormatters.percentage(task.progress))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                if task.status.isInProgress {
                    Button {
                        Task { await store.trackProgress(of: task.id) }
                    } label: {
                        Label("Track Progress", systemImage: "lock.iphone")
                    }
                }
            } footer: {
                if let trackingProblem = store.trackingProblem {
                    Text(trackingProblem)
                }
            }

            Section {
                Picker("Section", selection: $selectedSection) {
                    ForEach(DetailSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            switch selectedSection {
            case .overview:
                overviewSections
            case .files:
                filesSection
            case .trackers:
                trackersSection
            case .peers:
                peersSection
            }
        }
        .navigationTitle("Task Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if task.status.canPause {
                    Button {
                        Task { await store.pauseTasks([task.id]) }
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }
                } else if task.status.canResume {
                    Button {
                        Task { await store.resumeTasks([task.id]) }
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                    }
                }

                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .confirmationDialog("Delete Download?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Remove Task (Keep Files)", role: .destructive) {
                Task { await store.deleteTasks([task.id], forceComplete: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes \"\(task.title)\" from Download Station.")
        }
    }

    @ViewBuilder
    private var overviewSections: some View {
        Section("Transfer") {
            LabeledContent("Download Speed", value: SynqFormatters.speed(task.downloadSpeed))
            LabeledContent("Upload Speed", value: SynqFormatters.speed(task.uploadSpeed))
            LabeledContent("Downloaded", value: SynqFormatters.byteCount(task.downloadedBytes))
            LabeledContent("Total Size", value: SynqFormatters.byteCount(task.size))
            LabeledContent("Uploaded", value: SynqFormatters.byteCount(task.uploadedBytes))
            LabeledContent("Share Ratio", value: SynqFormatters.ratio(task.ratio))
            LabeledContent("ETA", value: SynqFormatters.eta(task.etaSeconds))
        }

        Section("Details") {
            LabeledContent("Type", value: task.type.displayName)
            LabeledContent("Owner", value: task.username)
            if let destination = task.additional?.detail?.destination {
                LabeledContent("Destination", value: destination)
            }
            if let seeders = task.additional?.detail?.connectedSeeders {
                LabeledContent("Seeders", value: "\(seeders)")
            }
            if let leechers = task.additional?.detail?.connectedLeechers {
                LabeledContent("Leechers", value: "\(leechers)")
            }
            if let errorMessage = task.statusExtra?.errorMessage {
                LabeledContent("Error", value: errorMessage)
                    .foregroundStyle(.red)
            }
            if let uri = task.additional?.detail?.uri, !uri.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Source URI")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(uri)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(4)
                }
            }
        }
    }

    @ViewBuilder
    private var filesSection: some View {
        let files = task.additional?.file ?? []
        if files.isEmpty {
            Section {
                ContentUnavailableView("No File Metadata", systemImage: "doc")
            }
        } else {
            Section("Files (\(files.count))") {
                ForEach(files) { file in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.filename)
                            .font(.subheadline)
                            .lineLimit(2)
                        ProgressView(value: file.progress)
                        HStack {
                            Text("\(SynqFormatters.byteCount(file.sizeDownloaded)) / \(SynqFormatters.byteCount(file.size))")
                            Spacer()
                            Text(SynqFormatters.percentage(file.progress))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private var trackersSection: some View {
        let trackers = task.additional?.tracker ?? []
        if trackers.isEmpty {
            Section {
                ContentUnavailableView("No Trackers", systemImage: "antenna.radiowaves.left.and.right")
            }
        } else {
            Section("Trackers (\(trackers.count))") {
                ForEach(trackers) { tracker in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tracker.url)
                            .font(.subheadline.monospaced())
                            .lineLimit(2)
                        HStack(spacing: 12) {
                            if let status = tracker.status {
                                Text(status)
                            }
                            if let seeds = tracker.seeds {
                                Text("Seeds: \(seeds)")
                            }
                            if let peers = tracker.peers {
                                Text("Peers: \(peers)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private var peersSection: some View {
        let peers = task.additional?.peer ?? []
        if peers.isEmpty {
            Section {
                ContentUnavailableView("No Connected Peers", systemImage: "person.2")
            }
        } else {
            Section("Peers (\(peers.count))") {
                ForEach(peers) { peer in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(peer.address)
                                .font(.subheadline.monospaced())
                            Spacer()
                            if let progress = peer.progress {
                                Text(SynqFormatters.percentage(progress))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        HStack(spacing: 12) {
                            if let agent = peer.agent, !agent.isEmpty {
                                Text(agent)
                            }
                            Spacer()
                            Text("↓ \(SynqFormatters.speed(peer.speedDownload))")
                            Text("↑ \(SynqFormatters.speed(peer.speedUpload))")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
