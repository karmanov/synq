import Foundation
import SynqKit
import Testing
@testable import Synq

@MainActor
@Suite("DownloadStore server changes", .serialized)
struct DownloadStoreTests {
    private let credentials = SyncInMemoryCredentialStore()
    private let store: DownloadStore

    init() throws {
        FakeNAS.reset()
        store = DownloadStore(
            credentialStore: credentials,
            userDefaults: try Self.emptyDefaults(),
            sessionConfiguration: FakeNAS.sessionConfiguration
        )
    }

    // MARK: - Saving

    @Test("Saving a server stores its password and loads its data")
    func saveStoresPassword() async throws {
        let home = profile("home")
        try await connect(home)

        #expect(try credentials.loadPassword(for: home.id) == "good")
        expectData(from: "home")
    }

    @Test("A failed edit keeps the working password and connection")
    func failedEditKeepsPassword() async throws {
        let home = profile("home")
        try await connect(home)

        await #expect(throws: SynologyError.self) {
            try await store.saveProfile(home, password: "wrong")
        }

        #expect(try credentials.loadPassword(for: home.id) == "good")
        #expect(store.isConnected)
        expectData(from: "home")
    }

    @Test("A failed new server leaves nothing behind")
    func failedNewServer() async throws {
        let home = profile("home")

        await #expect(throws: SynologyError.self) {
            try await store.saveProfile(home, password: "wrong")
        }

        #expect(try credentials.loadPassword(for: home.id) == nil)
        #expect(store.profiles.isEmpty)
    }

    @Test("Cancelling during sign-in saves nothing")
    func cancelledSave() async throws {
        let home = profile("home"), office = profile("office")
        try await connect(home)
        FakeNAS.configure("office") { $0.heldMethod = "login" }

        let save = Task { try await store.saveProfile(office, password: "good") }
        try await FakeNAS.waitForHeldRequest()
        save.cancel()

        await #expect(throws: (any Error).self) { try await save.value }
        #expect(store.profiles == [home])
        #expect(try credentials.loadPassword(for: office.id) == nil)
    }

    @Test("Cancelling just after sign-in succeeds saves nothing")
    func cancelledAfterSignIn() async throws {
        let home = profile("home"), office = profile("office")
        try await connect(home)
        FakeNAS.configure("office") { $0.heldMethod = "login" }

        let save = Task { try await store.saveProfile(office, password: "good") }
        try await FakeNAS.waitForHeldRequest()
        FakeNAS.releaseHeldRequests()
        // Blocks the main actor on purpose: sign-in finishes, but the store cannot continue before the cancel.
        usleep(500_000)
        save.cancel()

        // An unfinished sign-in would throw a SynologyError instead.
        await #expect(throws: CancellationError.self) { try await save.value }
        #expect(store.profiles == [home])
        #expect(try credentials.loadPassword(for: office.id) == nil)
    }

    @Test("A failed Keychain read is retried")
    func keychainReadIsRetried() async throws {
        let defaults = try Self.emptyDefaults()
        defaults.set(try JSONEncoder().encode([profile("home")]), forKey: "synq.serverProfiles.v1")
        let keychain = UnreliableCredentialStore()
        let store = DownloadStore(
            credentialStore: keychain,
            userDefaults: defaults,
            sessionConfiguration: FakeNAS.sessionConfiguration
        )

        await store.refresh()
        #expect(store.errorMessage == KeychainError.encodingError.localizedDescription)

        keychain.isAvailable = true
        await store.refresh()
        #expect(store.isConnected)
    }

    // MARK: - Changing servers

    @Test("Adding a server replaces the previous server's data")
    func addingServer() async throws {
        try await connect(profile("home"))
        try await connect(profile("office"))

        expectData(from: "office")
    }

    @Test("Deleting the active server loads the next one")
    func deletingActiveServer() async throws {
        let office = profile("office")
        try await connect(profile("home"))
        try await connect(office)

        await store.deleteProfile(office.id)
        try await settle()

        expectData(from: "home")
    }

    @Test("Deleting the last server clears everything")
    func deletingLastServer() async throws {
        let home = profile("home")
        try await connect(home)

        await store.deleteProfile(home.id)

        #expect(store.tasks.isEmpty)
        #expect(store.statistics == .zero)
        #expect(store.stationInfo == nil)
        #expect(store.stationConfig == nil)
        #expect(store.lastUpdated == nil)
        #expect(!store.isConnected)
    }

    @Test("Deleting another server keeps the current data and selection")
    func deletingInactiveServer() async throws {
        let home = profile("home")
        try await connect(home)
        try await connect(profile("office"))
        store.selectedTaskID = "office"

        await store.deleteProfile(home.id)

        #expect(store.selectedTaskID == "office")
        expectData(from: "office")
    }

    // MARK: - Late responses

    @Test("A refresh that finishes after a switch is ignored")
    func lateRefresh() async throws {
        let home = try await connectHomeThenOffice(holding: "list")

        let late = Task { await store.refresh() }
        try await FakeNAS.waitForHeldRequest()
        await store.selectProfile(home.id)
        // Stop polling first, or its next refresh would hide data written by the late response.
        try await settle()
        FakeNAS.releaseHeldRequests()
        await late.value

        expectData(from: "home")
        #expect(store.errorMessage == nil)
    }

    @Test("A task action that fails after a switch shows no error")
    func latePauseFailure() async throws {
        let home = try await connectHomeThenOffice(holding: "pause")

        let late = Task { await store.pauseTasks(["office"]) }
        try await FakeNAS.waitForHeldRequest()
        await store.selectProfile(home.id)
        try await settle()
        FakeNAS.releaseHeldRequests()
        await late.value

        #expect(store.errorMessage == nil)
    }

    @Test("A delete that finishes after a switch keeps the new selection")
    func lateDelete() async throws {
        let home = try await connectHomeThenOffice(holding: "delete")

        let late = Task { await store.deleteTasks(["home"]) }
        try await FakeNAS.waitForHeldRequest()
        await store.selectProfile(home.id)
        store.selectedTaskID = "home"
        FakeNAS.releaseHeldRequests()
        await late.value

        #expect(store.selectedTaskID == "home")
    }

    @Test("Deleting the selected task clears the selection")
    func deleteClearsSelection() async throws {
        try await connect(profile("home"))
        store.selectedTaskID = "home"

        await store.deleteTasks(["home"])

        #expect(store.selectedTaskID == nil)
    }

    // MARK: - Speed limits

    @Test("A failed config read is retried on the next refresh")
    func configIsRetried() async throws {
        FakeNAS.configure("home") { $0.failingConfigReads = 1 }
        try await connect(profile("home"))
        #expect(store.stationConfig == nil)

        await store.refresh()

        #expect(store.stationConfig?.defaultDestination == "home")
    }

    @Test("The config is not requested repeatedly for non-administrators")
    func configIsNotRetriedForNonAdmins() async throws {
        FakeNAS.configure("home") { $0.isManager = false }
        try await connect(profile("home"))
        let reads = FakeNAS.servers.withLock { $0["home"]?.configReads }

        await store.refresh()

        #expect(FakeNAS.servers.withLock { $0["home"]?.configReads } == reads)
        #expect(store.isConnected)
    }

    @Test("Limits are reloaded when reading them back after a change fails")
    func limitsAreReloaded() async throws {
        try await connect(profile("home"))
        FakeNAS.configure("home") { $0.failingConfigReads = 1 }

        try await store.updateSpeedLimits(maxDownloadKBps: 700, maxUploadKBps: 300)
        #expect(store.stationConfig == nil)
        await store.refresh()

        #expect(store.stationConfig?.btMaxDownload == 700)
        #expect(store.stationConfig?.btMaxUpload == 300)
    }

    // MARK: - Sorting

    @Test("Tasks are sorted by date added by default, newest first and undated last")
    func sortsNewestFirst() {
        func task(_ id: String, createTime: Int?) -> DownloadTask {
            DownloadTask(
                id: id, type: .bt, username: "user", title: id, size: 0, status: .downloading,
                additional: TaskAdditional(detail: TaskDetail(createTime: createTime))
            )
        }
        store.tasks = [
            task("oldest", createTime: 100),
            task("undated", createTime: nil),
            task("newest", createTime: 300),
            task("middle", createTime: 200)
        ]

        #expect(store.filteredTasks.map(\.id) == ["newest", "middle", "oldest", "undated"])
    }

    // MARK: - Helpers

    private static func emptyDefaults() throws -> UserDefaults {
        let name = "DownloadStoreTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func profile(_ name: String) -> ServerProfile {
        ServerProfile(name: name, baseURLString: "https://\(name).test", username: "user", pollingIntervalSeconds: 30)
    }

    /// Saves the server, then waits for its first refresh and stops polling.
    private func connect(_ profile: ServerProfile) async throws {
        try await store.saveProfile(profile, password: "good")
        try await settle()
    }

    private func connectHomeThenOffice(holding method: String) async throws -> ServerProfile {
        let home = profile("home")
        try await connect(home)
        try await connect(profile("office"))
        FakeNAS.configure("office") { $0.heldMethod = method }
        return home
    }

    private func settle() async throws {
        for _ in 0..<250 where store.lastUpdated == nil || store.isRefreshing {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(store.lastUpdated != nil && !store.isRefreshing)
        store.stopPolling()
    }

    private func expectData(from name: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(store.tasks.map(\.id) == [name], sourceLocation: sourceLocation)
        #expect(store.statistics.speedDownload == FakeNAS.speed(of: name), sourceLocation: sourceLocation)
        #expect(store.stationInfo?.versionString == name, sourceLocation: sourceLocation)
        #expect(store.stationConfig?.defaultDestination == name, sourceLocation: sourceLocation)
    }
}

private final class UnreliableCredentialStore: CredentialStore, @unchecked Sendable {
    var isAvailable = false

    func savePassword(_ password: String, for serverID: UUID) throws {}

    func loadPassword(for serverID: UUID) throws -> String? {
        guard isAvailable else { throw KeychainError.encodingError }
        return "good"
    }

    func deletePassword(for serverID: UUID) throws {}
}
