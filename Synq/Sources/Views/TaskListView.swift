import SwiftUI
import SynqKit

struct TaskListView: View {
    @Bindable var store: DownloadStore
    let showCompactFilterBar: Bool
    let onAddDownload: () -> Void
    let onOpenSettings: () -> Void

    @State private var isEditingSelection = false
    @State private var multiSelection: Set<DownloadTask.ID> = []
    @State private var taskPendingDelete: [DownloadTask.ID]?

    var body: some View {
        Group {
            if isEditingSelection {
                List(selection: $multiSelection) {
                    listContent
                }
            } else if showCompactFilterBar {
                // In a navigation stack, a selectable list would select a tapped row instead of opening it.
                List {
                    listContent
                }
            } else {
                List(selection: $store.selectedTaskID) {
                    listContent
                }
            }
        }
        .environment(\.editMode, .constant(isEditingSelection ? .active : .inactive))
        .searchable(text: $store.searchText, prompt: "Search downloads")
        .refreshable {
            await store.refresh()
        }
        .onChange(of: store.connectionID) {
            // Task IDs are only meaningful on the server they came from.
            isEditingSelection = false
            multiSelection.removeAll()
            taskPendingDelete = nil
        }
        .navigationTitle(store.selectedFilter.title)
        .toolbar {
            taskToolbar
        }
        .confirmationDialog(
            "Delete Download?",
            isPresented: Binding(
                get: { taskPendingDelete != nil },
                set: { if !$0 { taskPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Task (Keep Files)", role: .destructive) {
                guard let ids = taskPendingDelete else { return }
                taskPendingDelete = nil
                isEditingSelection = false
                multiSelection.removeAll()
                Task { await store.deleteTasks(ids, forceComplete: false) }
            }
            Button("Cancel", role: .cancel) {
                taskPendingDelete = nil
            }
        } message: {
            Text("This removes the selected task(s) from Synology Download Station.")
        }
    }

    @ViewBuilder
    private var listContent: some View {
            if showCompactFilterBar {
                Section {
                    StatsBannerView(store: store)
                }
            }

            if let errorMessage = store.errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            if let trackingProblem = store.trackingProblem {
                Section {
                    Label(trackingProblem, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if store.filteredTasks.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(
                            store.searchText.isEmpty ? "No Downloads" : "No Matching Downloads",
                            systemImage: "arrow.down.doc"
                        )
                    } description: {
                        Text(
                            store.searchText.isEmpty
                            ? "Tap + to add a magnet link, URL, or torrent file."
                            : "Try clearing your search or switching the status filter."
                        )
                    } actions: {
                        if store.searchText.isEmpty {
                            Button("Add Download", action: onAddDownload)
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(store.filteredTasks) { task in
                        NavigationLink(value: task.id) {
                            TaskRowView(task: task)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if task.status.canPause {
                                Button {
                                    Task { await store.pauseTasks([task.id]) }
                                } label: {
                                    Label("Pause", systemImage: "pause.fill")
                                }
                                .tint(.orange)
                            } else if task.status.canResume {
                                Button {
                                    Task { await store.resumeTasks([task.id]) }
                                } label: {
                                    Label("Resume", systemImage: "play.fill")
                                }
                                .tint(.green)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                taskPendingDelete = [task.id]
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            if task.status.isInProgress {
                                Button {
                                    Task { await store.trackProgress(of: task.id) }
                                } label: {
                                    Label("Track Progress", systemImage: "lock.iphone")
                                }
                            }
                            if task.status.canPause {
                                Button {
                                    Task { await store.pauseTasks([task.id]) }
                                } label: {
                                    Label("Pause", systemImage: "pause")
                                }
                            }
                            if task.status.canResume {
                                Button {
                                    Task { await store.resumeTasks([task.id]) }
                                } label: {
                                    Label("Resume", systemImage: "play")
                                }
                            }
                            if let uri = task.additional?.detail?.uri, !uri.isEmpty {
                                Button {
                                    UIPasteboard.general.string = uri
                                } label: {
                                    Label("Copy Source URL", systemImage: "doc.on.doc")
                                }
                            }
                            Divider()
                            Button(role: .destructive) {
                                taskPendingDelete = [task.id]
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
    }

    @ToolbarContentBuilder
    private var taskToolbar: some ToolbarContent {
            if showCompactFilterBar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gear")
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort By", selection: $store.sortOrder) {
                        ForEach(TaskSortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }

                    if showCompactFilterBar {
                        Divider()
                        Picker("Filter", selection: $store.selectedFilter) {
                            ForEach(TaskFilter.allCases) { filter in
                                Label("\(filter.title) (\(store.count(for: filter)))", systemImage: filter.systemImage)
                                    .tag(filter)
                            }
                        }
                    }

                    Divider()

                    Button {
                        Task { await store.pauseAllActive() }
                    } label: {
                        Label("Pause All", systemImage: "pause.circle")
                    }

                    Button {
                        Task { await store.resumeAllPaused() }
                    } label: {
                        Label("Resume All", systemImage: "play.circle")
                    }

                    Divider()

                    Button {
                        withAnimation {
                            isEditingSelection.toggle()
                            multiSelection.removeAll()
                        }
                    } label: {
                        Label(isEditingSelection ? "Done Selecting" : "Select Multiple", systemImage: "checklist")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }

                Button(action: onAddDownload) {
                    Image(systemName: "plus")
                }
            }

            if isEditingSelection && !multiSelection.isEmpty {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        let ids = Array(multiSelection)
                        isEditingSelection = false
                        multiSelection.removeAll()
                        Task { await store.pauseTasks(ids) }
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                    }

                    Button {
                        let ids = Array(multiSelection)
                        isEditingSelection = false
                        multiSelection.removeAll()
                        Task { await store.resumeTasks(ids) }
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                    }

                    Spacer()

                    Button(role: .destructive) {
                        taskPendingDelete = Array(multiSelection)
                    } label: {
                        Label("Delete (\(multiSelection.count))", systemImage: "trash")
                    }
                }
            }
    }
}

private struct StatsBannerView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let store: DownloadStore

    var body: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))

        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.activeProfile?.name ?? "Synology NAS")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(store.isConnected ? "Connected" : "Reconnecting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !isStacked { Spacer() }

            VStack(alignment: isStacked ? .leading : .trailing, spacing: 2) {
                Label(SynqFormatters.speed(store.statistics.speedDownload), systemImage: "arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .monospacedDigit()
                Label(SynqFormatters.speed(store.statistics.speedUpload), systemImage: "arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .monospacedDigit()
            }
            .labelStyle(CompactLabelStyle())
            .fixedSize()
        }
        .padding(.vertical, 2)
    }
}
