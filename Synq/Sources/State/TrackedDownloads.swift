import Foundation
import SynqKit

/// The downloads the Live Activity follows, and what it says about them.
struct TrackedDownloads {
    enum Status: Equatable {
        case inProgress(DownloadActivityAttributes.ContentState)
        /// `nil` when the last tracked download was removed from the server.
        case ended(DownloadActivityAttributes.ContentState?)
    }

    /// The last one is shown first.
    private(set) var ids: [DownloadTask.ID] = []

    mutating func add(_ newIDs: [DownloadTask.ID]) {
        ids.removeAll { newIDs.contains($0) }
        ids += newIDs
    }

    /// Stops following downloads that are no longer in progress.
    mutating func update(with tasks: [DownloadTask]) -> Status {
        let tracked = ids.compactMap { id in tasks.first { $0.id == id } }
        let lastID = ids.last
        let running = tracked.filter(\.status.isInProgress)
        ids = running.map(\.id)

        guard let shown = running.last else {
            return .ended(tracked.last { $0.id == lastID }.map { state(for: $0) })
        }
        return .inProgress(state(for: shown))
    }

    private func state(for task: DownloadTask) -> DownloadActivityAttributes.ContentState {
        .init(
            // A Live Activity's data may not exceed 4 KB, and until a magnet link's metadata arrives,
            // its title can be the whole link.
            title: String(task.title.prefix(200)),
            detail: Self.detail(for: task),
            progress: task.progress,
            otherCount: max(0, ids.count - 1),
            trackedIDs: ids.suffix(100)
        )
    }

    private static func detail(for task: DownloadTask) -> String {
        let percentage = SynqFormatters.percentage(task.progress)
        switch task.status {
        case .downloading:
            var parts = [
                percentage,
                "↓ \(SynqFormatters.speed(task.downloadSpeed))",
                "↑ \(SynqFormatters.speed(task.uploadSpeed))"
            ]
            if let eta = task.etaSeconds {
                parts.append("\(SynqFormatters.eta(eta)) left")
            }
            return parts.joined(separator: " - ")
        case .finished, .seeding:
            return TaskStatus.finished.displayName
        case .error:
            return task.statusExtra?.errorMessage ?? task.status.displayName
        default:
            return "\(percentage) - \(task.status.displayName)"
        }
    }
}

/// Download Station does not return the ID of a task it creates, so a new download is recognized by comparing lists.
struct AddedDownload {
    let knownIDs: Set<DownloadTask.ID>
    /// After this, a new task was probably added by someone else.
    var deadline = Date(timeIntervalSinceNow: 90)

    var isExpired: Bool { deadline < .now }

    func newIDs(in tasks: [DownloadTask]) -> [DownloadTask.ID] {
        isExpired ? [] : tasks.map(\.id).filter { !knownIDs.contains($0) }
    }
}
