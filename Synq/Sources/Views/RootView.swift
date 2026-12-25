import SwiftUI
import SynqKit

struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Bindable var store: DownloadStore

    @State private var showAddDownload = false
    @State private var showSettings = false
    @State private var showAddServer = false

    var body: some View {
        Group {
            if store.profiles.isEmpty {
                onboardingView
            } else if horizontalSizeClass == .regular {
                splitView
            } else {
                compactView
            }
        }
        .sheet(isPresented: $showAddDownload) {
            AddDownloadSheet(store: store)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store)
        }
        .sheet(isPresented: $showAddServer) {
            ServerSetupSheet(store: store)
        }
    }

    private var onboardingView: some View {
        ContentUnavailableView {
            Label("Welcome to Synq", systemImage: "externaldrive.connected.to.line.below")
        } description: {
            Text("Connect to your Synology NAS to monitor and manage Download Station tasks from iPhone and iPad.")
        } actions: {
            Button("Connect to Synology NAS") {
                showAddServer = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var splitView: some View {
        NavigationSplitView {
            SidebarView(
                store: store,
                onOpenSettings: { showSettings = true },
                onOpenAddServer: { showAddServer = true }
            )
        } content: {
            TaskListView(
                store: store,
                showCompactFilterBar: false,
                onAddDownload: { showAddDownload = true },
                onOpenSettings: { showSettings = true }
            )
        } detail: {
            if let task = store.selectedTask {
                TaskDetailView(store: store, task: task)
            } else {
                ContentUnavailableView(
                    "Select a Download",
                    systemImage: "arrow.down.circle",
                    description: Text("Choose a task from the list to inspect files, trackers, peers, and transfer stats.")
                )
            }
        }
    }

    private var compactView: some View {
        NavigationStack {
            TaskListView(
                store: store,
                showCompactFilterBar: true,
                onAddDownload: { showAddDownload = true },
                onOpenSettings: { showSettings = true }
            )
            .navigationDestination(for: DownloadTask.ID.self) { taskID in
                if let task = store.tasks.first(where: { $0.id == taskID }) {
                    TaskDetailView(store: store, task: task)
                } else {
                    ContentUnavailableView("Task Unavailable", systemImage: "exclamationmark.circle")
                }
            }
        }
    }
}
