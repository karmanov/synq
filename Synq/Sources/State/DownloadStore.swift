import Foundation
import Observation
import SynqKit

public enum TaskFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case active
    case downloading
    case seeding
    case paused
    case completed
    case error

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .active: "Active"
        case .downloading: "Downloading"
        case .seeding: "Seeding"
        case .paused: "Paused"
        case .completed: "Completed"
        case .error: "Error"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .active: "bolt.circle"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .paused: "pause.circle"
        case .completed: "checkmark.circle"
        case .error: "exclamationmark.triangle"
        }
    }

    public func matches(_ task: DownloadTask) -> Bool {
        switch self {
        case .all:
            true
        case .active:
            task.status.isActive
        case .downloading:
            task.status == .downloading || task.status == .waiting || task.status == .filehostingWaiting
        case .seeding:
            task.status == .seeding
        case .paused:
            task.status == .paused
        case .completed:
            task.status == .finished || task.status == .finishing || task.status == .extracting
        case .error:
            task.status == .error
        }
    }
}

public enum TaskSortOrder: String, CaseIterable, Identifiable, Sendable {
    case dateAdded
    case title
    case progress
    case downloadSpeed
    case size

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dateAdded: "Date Added"
        case .title: "Name"
        case .progress: "Progress"
        case .downloadSpeed: "Speed"
        case .size: "Size"
        }
    }
}

@MainActor
@Observable
public final class DownloadStore {
    private enum DefaultsKey {
        static let profiles = "synq.serverProfiles.v1"
        static let selectedProfileID = "synq.selectedProfileID.v1"
    }

    public var profiles: [ServerProfile] = []
    public var selectedProfileID: UUID?

    public var tasks: [DownloadTask] = []
    public var statistics: DownloadStatistic = .zero
    public var stationInfo: DownloadStationInfo?
    public var stationConfig: DownloadStationConfig?

    public var selectedFilter: TaskFilter = .all
    public var sortOrder: TaskSortOrder = .dateAdded
    public var searchText: String = ""
    public var selectedTaskID: DownloadTask.ID?

    public var isRefreshing = false
    public var isConnected = false
    public var lastUpdated: Date?
    public var errorMessage: String?

    private let credentialStore: CredentialStore
    private let userDefaults: UserDefaults
    private let sessionConfiguration: URLSessionConfiguration
    private var client: SynologyClientProtocol?
    /// Changes with every client, so async work and views can tell that the server was replaced.
    public private(set) var connectionID = UUID()
    private var pollingTask: Task<Void, Never>?
    private let tracker = DownloadTracker()
    private var addedDownload: AddedDownload?

    public init(
        credentialStore: CredentialStore = KeychainStore(),
        userDefaults: UserDefaults = .standard,
        sessionConfiguration: URLSessionConfiguration = .ephemeral
    ) {
        self.credentialStore = credentialStore
        self.userDefaults = userDefaults
        self.sessionConfiguration = sessionConfiguration
        loadProfiles()
        if let activeProfile {
            self.client = try? storedClient(for: activeProfile)
        }
        tracker.pollingInterval = { [weak self] in self?.pollingInterval ?? 5 }
        tracker.poll = { [weak self] in
            // In the foreground, regular polling already keeps the Live Activity current.
            guard let self, self.pollingTask == nil else { return }
            await self.refresh()
        }
    }

    private var pollingInterval: TimeInterval {
        max(2.0, activeProfile?.pollingIntervalSeconds ?? 5.0)
    }

    public var activeProfile: ServerProfile? {
        guard let selectedProfileID else { return profiles.first }
        return profiles.first(where: { $0.id == selectedProfileID }) ?? profiles.first
    }

    public var filteredTasks: [DownloadTask] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = tasks.filter { task in
            guard selectedFilter.matches(task) else { return false }
            if query.isEmpty { return true }
            return task.title.lowercased().contains(query)
        }

        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .dateAdded:
                (lhs.additional?.detail?.createTime ?? 0) > (rhs.additional?.detail?.createTime ?? 0)
            case .title:
                lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .progress:
                lhs.progress > rhs.progress
            case .downloadSpeed:
                lhs.downloadSpeed > rhs.downloadSpeed
            case .size:
                lhs.size > rhs.size
            }
        }
    }

    public var selectedTask: DownloadTask? {
        guard let selectedTaskID else { return nil }
        return tasks.first(where: { $0.id == selectedTaskID })
    }

    public func count(for filter: TaskFilter) -> Int {
        tasks.count(where: { filter.matches($0) })
    }

    // MARK: - Polling Lifecycle

    public func startPolling() {
        stopPolling()
        guard activeProfile != nil else { return }

        pollingTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: .seconds(self.pollingInterval))
            }
        }
    }

    public func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: - Profile Management

    public func saveProfile(_ profile: ServerProfile, password: String) async throws {
        // Sign in before touching the Keychain, so a failed attempt keeps the working password.
        let newClient = makeClient(for: profile, password: password)
        try await newClient.authenticate()
        try Task.checkCancellation()
        try credentialStore.savePassword(password, for: profile.id)

        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }

        selectedProfileID = profile.id
        persistProfiles()
        replaceClient(with: newClient)
        self.isConnected = true
        startPolling()
    }

    public func selectProfile(_ id: UUID) async {
        guard profiles.contains(where: { $0.id == id }) else { return }
        selectedProfileID = id
        persistProfiles()

        if let profile = activeProfile {
            replaceClient(with: try? storedClient(for: profile))
            await refreshAndPoll()
        }
    }

    public func deleteProfile(_ id: UUID) async {
        let wasActive = activeProfile?.id == id
        try? credentialStore.deletePassword(for: id)
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id {
            selectedProfileID = profiles.first?.id
        }
        persistProfiles()
        guard wasActive else { return }

        if let profile = activeProfile {
            replaceClient(with: try? storedClient(for: profile))
            await refreshAndPoll()
        } else {
            stopPolling()
            replaceClient(with: nil)
        }
    }

    /// Gives each client its own copy of the password, so a replaced client cannot pick up a newer one.
    private func makeClient(for profile: ServerProfile, password: String?) -> SynologyClient {
        let credentials = password.map { [profile.id: $0] } ?? [:]
        return SynologyClient(
            profile: profile,
            credentialStore: SyncInMemoryCredentialStore(initial: credentials),
            session: URLSession(configuration: sessionConfiguration)
        )
    }

    private func storedClient(for profile: ServerProfile) throws -> SynologyClient {
        makeClient(for: profile, password: try credentialStore.loadPassword(for: profile.id))
    }

    private func refreshAndPoll() async {
        let connectionID = connectionID
        await refresh()
        guard connectionID == self.connectionID else { return }
        startPolling()
    }

    /// Clears everything loaded from the previous server.
    private func replaceClient(with newClient: SynologyClientProtocol?) {
        client = newClient
        tracker.stop()
        addedDownload = nil
        connectionID = UUID()
        tasks = []
        statistics = .zero
        stationInfo = nil
        stationConfig = nil
        selectedTaskID = nil
        isRefreshing = false
        isConnected = false
        lastUpdated = nil
        errorMessage = nil
    }

    public func existingPassword(for profileID: UUID) -> String {
        (try? credentialStore.loadPassword(for: profileID)) ?? ""
    }

    // MARK: - Data & Task Actions

    public func refresh() async {
        if client == nil, let activeProfile {
            // The Keychain could not be read when this server became active, so try again.
            do {
                client = try storedClient(for: activeProfile)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        guard let client else { return }
        if isRefreshing { return }
        isRefreshing = true
        let connectionID = connectionID
        defer {
            if connectionID == self.connectionID { isRefreshing = false }
        }

        do {
            async let fetchedTasks = client.listTasks()
            async let fetchedStats = client.getStatistics()

            let (taskList, stats) = try await (fetchedTasks, fetchedStats)
            guard connectionID == self.connectionID else { return }
            self.tasks = taskList
            self.statistics = stats
            self.isConnected = true
            self.lastUpdated = Date()
            self.errorMessage = nil

            let isFirstLoad = stationInfo == nil
            if isFirstLoad {
                let info = try? await client.getInfo()
                guard connectionID == self.connectionID else { return }
                self.stationInfo = info
            }
            // DSM only lets administrators read the config, so don't keep asking for other users.
            if stationConfig == nil, isFirstLoad || stationInfo?.isManager != false {
                let config = try? await client.getConfig()
                guard connectionID == self.connectionID else { return }
                self.stationConfig = config
            }
            await updateLiveActivity()
        } catch {
            guard connectionID == self.connectionID else { return }
            self.isConnected = false
            self.errorMessage = error.localizedDescription
        }
    }

    public func createTask(uri: String, destination: String?) async throws {
        guard let client else { throw SynologyError.notAuthenticated }
        try await add { try await client.createTask(uri: uri, destination: destination) }
    }

    public func createTask(fileURL: URL, destination: String?) async throws {
        guard let client else { throw SynologyError.notAuthenticated }
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { fileURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: fileURL)
        try await add {
            try await client.createTask(fileData: data, filename: fileURL.lastPathComponent, destination: destination)
        }
    }

    private func add(_ create: () async throws -> Void) async throws {
        let connectionID = connectionID
        // A new download is found by comparing lists, so start from a current one.
        await refreshAfterCurrent()
        try Task.checkCancellation()
        guard connectionID == self.connectionID else { throw CancellationError() }
        // If that refresh failed, tasks from other sources could look new too.
        let knownIDs = isConnected ? Set(tasks.map(\.id)) : nil
        try await create()
        guard connectionID == self.connectionID else { return }
        addedDownload = knownIDs.map { AddedDownload(knownIDs: $0) }
        await refreshAfterCurrent()
    }

    /// A refresh that is already running may have asked the server too early to include the latest change.
    private func refreshAfterCurrent() async {
        while isRefreshing, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        await refresh()
    }

    // MARK: - Live Activity

    /// Why tracking a download did not work fully, if it did not.
    public var trackingProblem: String? { tracker.problem }

    public func trackProgress(of id: DownloadTask.ID) async {
        await tracker.track([id], in: tasks)
    }

    private func updateLiveActivity() async {
        if let addedDownload {
            let newIDs = addedDownload.newIDs(in: tasks)
            if !newIDs.isEmpty || addedDownload.isExpired {
                self.addedDownload = nil
            }
            if !newIDs.isEmpty, DownloadTracker.isAvailable {
                await tracker.track(newIDs, in: tasks)
                return
            }
        }
        await tracker.update(with: tasks)
    }

    public func folders(in folder: RemoteFolder?) async throws -> [RemoteFolder] {
        guard let client else { throw SynologyError.notAuthenticated }
        return try await client.listFolders(in: folder)
    }

    public func pauseTasks(_ ids: [String]) async {
        await performAction(on: ids) { try await $0.pauseTasks(ids: ids) }
    }

    public func resumeTasks(_ ids: [String]) async {
        await performAction(on: ids) { try await $0.resumeTasks(ids: ids) }
    }

    public func deleteTasks(_ ids: [String], forceComplete: Bool = false) async {
        await performAction(on: ids) {
            try await $0.deleteTasks(ids: ids, forceComplete: forceComplete)
        } onSuccess: {
            if let selectedTaskID, ids.contains(selectedTaskID) {
                self.selectedTaskID = nil
            }
        }
    }

    private func performAction(
        on ids: [String],
        _ action: (SynologyClientProtocol) async throws -> Void,
        onSuccess: () -> Void = {}
    ) async {
        guard let client, !ids.isEmpty else { return }
        let connectionID = connectionID
        do {
            try await action(client)
            guard connectionID == self.connectionID else { return }
            onSuccess()
            await refresh()
        } catch {
            guard connectionID == self.connectionID else { return }
            errorMessage = error.localizedDescription
        }
    }

    public func pauseAllActive() async {
        let ids = tasks.filter { $0.status.canPause }.map(\.id)
        await pauseTasks(ids)
    }

    public func resumeAllPaused() async {
        let ids = tasks.filter { $0.status.canResume }.map(\.id)
        await resumeTasks(ids)
    }

    public func updateSpeedLimits(maxDownloadKBps: Int, maxUploadKBps: Int) async throws {
        guard let client else { throw SynologyError.notAuthenticated }
        let connectionID = connectionID
        try await client.setServerConfig(
            btMaxDownload: maxDownloadKBps,
            btMaxUpload: maxUploadKBps,
            defaultDestination: nil
        )
        let config = try? await client.getConfig()
        guard connectionID == self.connectionID else { return }
        // If the reload failed, nil makes the next refresh fetch it again.
        self.stationConfig = config
    }

    // MARK: - Persistence (Non-Secret Metadata Only)

    private func loadProfiles() {
        guard let data = userDefaults.data(forKey: DefaultsKey.profiles),
              let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) else {
            return
        }
        self.profiles = decoded
        if let rawID = userDefaults.string(forKey: DefaultsKey.selectedProfileID),
           let uuid = UUID(uuidString: rawID) {
            self.selectedProfileID = uuid
        } else {
            self.selectedProfileID = decoded.first?.id
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            userDefaults.set(data, forKey: DefaultsKey.profiles)
        }
        userDefaults.set(selectedProfileID?.uuidString, forKey: DefaultsKey.selectedProfileID)
    }
}
