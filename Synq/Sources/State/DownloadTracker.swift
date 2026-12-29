import ActivityKit
import BackgroundTasks
import Foundation
import Observation
import SynqKit

/// Shows tracked downloads in a Live Activity, and asks iOS for background time to keep it current.
@MainActor
@Observable
final class DownloadTracker {
    private typealias Card = Activity<DownloadActivityAttributes>
    private typealias CardState = DownloadActivityAttributes.ContentState

    /// Why the last tracked download has no card, or a card that only updates while Synq is open.
    private(set) var problem: String?

    @ObservationIgnored var pollingInterval: () -> TimeInterval = { 5 }
    /// Called at the polling interval while iOS keeps Synq running for the Live Activity.
    @ObservationIgnored var poll: () async -> Void = {}

    @ObservationIgnored private var downloads = TrackedDownloads()
    @ObservationIgnored private var cardID: Card.ID?
    @ObservationIgnored private var cardState: CardState?
    /// Set from the request until the task ends, so late callbacks of an earlier request can be told apart.
    @ObservationIgnored private var backgroundTaskID: String?
    @ObservationIgnored private var backgroundTask: BGContinuedProcessingTask?
    @ObservationIgnored private var backgroundPolling: Task<Void, Never>?

    init() {
        // A card outlives the app process, so pick up the one an earlier launch left.
        if let card = Card.activities.first(where: Self.isLive) {
            cardID = card.id
            cardState = card.content.state
            downloads.add(card.content.state.trackedIDs)
        }
    }

    static var isAvailable: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func track(_ ids: [DownloadTask.ID], in tasks: [DownloadTask]) async {
        problem = nil
        guard Self.isAvailable else {
            problem = "Live Activities are turned off for Synq. Turn them on in the Settings app."
            return
        }
        endIfDismissed()
        downloads.add(ids)
        await show(downloads.update(with: tasks))
        if cardID != nil {
            requestBackgroundTime()
        }
    }

    func update(with tasks: [DownloadTask]) async {
        endIfDismissed()
        guard cardID != nil else { return }
        await show(downloads.update(with: tasks))
    }

    func stop() {
        downloads = TrackedDownloads()
        problem = nil
        if let cardID {
            self.cardID = nil
            Task { await Self.end([cardID], showing: nil) }
        }
        Self.complete(detachBackgroundTask())
    }

    // MARK: - Live Activity

    // `Activity` is not Sendable, so these look it up by ID instead of receiving it from the main actor.

    /// iOS ignores an update whose `timestamp` is older than the one already shown.
    private nonisolated static func update(
        _ id: Card.ID, to state: CardState, staleDate: Date, timestamp: Date
    ) async {
        await Card.activities.first { $0.id == id }?
            .update(ActivityContent(state: state, staleDate: staleDate), timestamp: timestamp)
    }

    /// Leaves `state` on the Lock Screen, or removes the cards if there is none.
    private nonisolated static func end(_ ids: [Card.ID], showing state: CardState?) async {
        for card in Card.activities where ids.contains(card.id) {
            await card.end(
                state.map { ActivityContent(state: $0, staleDate: nil) },
                dismissalPolicy: state == nil ? .immediate : .default
            )
        }
    }

    private static func isLive(_ card: Card) -> Bool {
        card.activityState == .active || card.activityState == .stale
    }

    private func endIfDismissed() {
        guard let cardID else { return }
        if !Card.activities.contains(where: { $0.id == cardID && Self.isLive($0) }) { stop() }
    }

    private func show(_ status: TrackedDownloads.Status) async {
        switch status {
        case .inProgress(let state):
            // If updates stop, iOS marks the card as stale at this time and it asks the user to open Synq.
            let staleDate = Date(timeIntervalSinceNow: max(60, pollingInterval() * 3))
            cardState = state
            if let backgroundTask {
                backgroundTask.progress.completedUnitCount = Self.units(for: state)
                backgroundTask.updateTitle(state.title, subtitle: state.detail)
            }
            if let cardID {
                await Self.update(cardID, to: state, staleDate: staleDate, timestamp: .now)
            } else {
                start(ActivityContent(state: state, staleDate: staleDate))
            }
        case .ended(let state):
            problem = nil
            // Another download can be tracked while the card ends, and needs a background task of its own.
            let finishedTask = detachBackgroundTask()
            if let cardID {
                self.cardID = nil
                await Self.end([cardID], showing: state)
            }
            Self.complete(finishedTask)
        }
    }

    private func start(_ content: ActivityContent<CardState>) {
        do {
            let finishedCardIDs = Card.activities.map(\.id)
            cardID = try Card.request(attributes: DownloadActivityAttributes(), content: content).id
            Task { await Self.end(finishedCardIDs, showing: nil) }
        } catch {
            downloads = TrackedDownloads()
            problem = "The Live Activity could not start: \(error.localizedDescription)"
        }
    }

    // MARK: - Background time

    private static let progressUnits: Int64 = 1000

    private static func units(for state: CardState) -> Int64 {
        Int64(state.progress * Double(progressUnits))
    }

    private func requestBackgroundTime() {
        guard backgroundTaskID == nil, let state = cardState else { return }
        // iOS terminates an app that registers the same identifier twice. The prefix is declared in project.yml.
        let identifier = "\(Bundle.main.bundleIdentifier ?? "").track.\(UUID().uuidString)"
        guard Self.register(identifier, for: self) else {
            problem = "The Live Activity only updates while Synq is open: background task not registered."
            return
        }
        backgroundTaskID = identifier
        // iOS may take a while to answer, so nothing waits for this.
        Task {
            do {
                try await Self.submit(identifier, title: state.title, subtitle: state.detail)
            } catch {
                guard backgroundTaskID == identifier else { return }
                backgroundTaskID = nil
                problem = "The Live Activity only updates while Synq is open: \(error.localizedDescription)"
            }
        }
    }

    /// Not isolated to the main actor, because requests must not be submitted from the main thread.
    @concurrent
    private nonisolated static func submit(_ identifier: String, title: String, subtitle: String) async throws {
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        try await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    /// Not isolated to the main actor, so the handler does not inherit an isolation that iOS knows nothing about.
    private nonisolated static func register(_ identifier: String, for tracker: DownloadTracker) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            nonisolated(unsafe) let continuedTask = task
            MainActor.assumeIsolated { tracker.run(continuedTask) }
        }
    }

    private func run(_ task: BGContinuedProcessingTask) {
        let identifier = task.identifier
        guard backgroundTaskID == identifier, let state = cardState else {
            task.setTaskCompleted(success: true)
            return
        }
        backgroundTask = task
        task.progress.totalUnitCount = Self.progressUnits
        task.progress.completedUnitCount = Self.units(for: state)
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in await self?.backgroundTimeExpired(for: identifier) }
        }
        backgroundPolling = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.poll()
                // Without a connection, polls do not reach `update(with:)`.
                self.endIfDismissed()
                try? await Task.sleep(for: .seconds(self.pollingInterval()))
            }
        }
    }

    private func backgroundTimeExpired(for identifier: String) async {
        guard backgroundTaskID == identifier, let task = detachBackgroundTask() else { return }
        problem = "iOS stopped updating the Live Activity in the background. Use Track Progress to continue."
        if let cardID, let cardState {
            await Self.update(cardID, to: cardState, staleDate: .now, timestamp: .now)
        }
        task.setTaskCompleted(success: false)
    }

    /// Forgets the background task and stops its polling. The caller completes the task.
    private func detachBackgroundTask() -> BGContinuedProcessingTask? {
        defer {
            backgroundTask = nil
            backgroundTaskID = nil
        }
        backgroundPolling?.cancel()
        backgroundPolling = nil
        return backgroundTask
    }

    private static func complete(_ task: BGContinuedProcessingTask?) {
        guard let task else { return }
        task.progress.completedUnitCount = task.progress.totalUnitCount
        task.setTaskCompleted(success: true)
    }
}
