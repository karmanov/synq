import Foundation
import SynqKit
import Testing
@testable import Synq

@Suite("Downloads in the Live Activity")
struct TrackedDownloadsTests {
    private var downloads = TrackedDownloads()

    @Test("Shows progress, speeds and time left")
    func downloadingDetail() throws {
        let state = try inProgress(["a"], [task("a", downloaded: 660, down: 2, up: 1)])

        #expect(state.title == "Title a")
        #expect(state.progress == 0.66)
        #expect(state.detail == [
            SynqFormatters.percentage(0.66),
            "↓ \(SynqFormatters.speed(2))",
            "↑ \(SynqFormatters.speed(1))",
            "\(SynqFormatters.eta(170)) left"
        ].joined(separator: " - "))
    }

    @Test("Shows the latest tracked download and counts only the other tracked ones")
    func latestFirst() throws {
        let state = try inProgress(["a", "b", "c"], ["a", "b", "c", "untracked"].map { task($0) })

        #expect(state.title == "Title c")
        #expect(state.otherCount == 2)
        #expect(state.trackedIDs == ["a", "b", "c"])
    }

    @Test("Tracking a download again brings it to the front without counting it twice")
    func trackAgain() throws {
        let state = try inProgress(["a", "b", "a"], [task("a"), task("b")])

        #expect(state.title == "Title a")
        #expect(state.otherCount == 1)
    }

    @Test("Moves to the next download when the shown one finishes", arguments: [TaskStatus.finished, .seeding, .error, .paused])
    func movesOn(status: TaskStatus) throws {
        let state = try inProgress(["a", "b"], [task("a"), task("b", status)])

        #expect(state.title == "Title a")
        #expect(state.otherCount == 0)
    }

    @Test("Ends with the result of the last download", arguments: [
        (TaskStatus.finished, "Completed"), (.seeding, "Completed"), (.error, "Disk is full")
    ])
    func ends(status: TaskStatus, detail: String) {
        var downloads = downloads
        downloads.add(["a"])

        guard case .ended(let state) = downloads.update(with: [task("a", status, error: "disk_full")]) else {
            Issue.record("Still in progress")
            return
        }
        #expect(state?.detail == detail)
        #expect(downloads.ids.isEmpty)
    }

    @Test("Ends without a result when the download was removed")
    func removed() {
        var downloads = downloads
        downloads.add(["a"])

        #expect(downloads.update(with: [task("b")]) == .ended(nil))
    }

    @Test("Stays within the 4 KB limit when the title is a long magnet link and many downloads are tracked")
    func longTitleAndManyDownloads() throws {
        let magnet = "magnet:?xt=" + String(repeating: "x", count: 8000)
        let ids = (1...500).map { "dbid_\($0)" }
        let state = try inProgress(ids, ids.map { task($0, title: magnet) })

        #expect(try JSONEncoder().encode(state).count < 4096)
    }

    @Test("An added download is the one that was not listed before")
    func addedDownload() {
        let added = AddedDownload(knownIDs: ["a"])

        #expect(added.newIDs(in: [task("a")]).isEmpty)
        #expect(added.newIDs(in: [task("a"), task("b")]) == ["b"])
    }

    @Test("A download that appears long after adding is not taken for the added one")
    func addedDownloadExpires() {
        let added = AddedDownload(knownIDs: ["a"], deadline: .distantPast)

        #expect(added.newIDs(in: [task("a"), task("b")]).isEmpty)
    }

    // MARK: - Helpers

    private func inProgress(
        _ ids: [String], _ tasks: [DownloadTask]
    ) throws -> DownloadActivityAttributes.ContentState {
        var downloads = downloads
        for id in ids { downloads.add([id]) }
        guard case .inProgress(let state) = downloads.update(with: tasks) else {
            throw CancellationError()
        }
        return state
    }

    private func task(
        _ id: String, _ status: TaskStatus = .downloading, title: String? = nil,
        downloaded: Int64 = 0, down: Int64 = 0, up: Int64 = 0, error: String? = nil
    ) -> DownloadTask {
        DownloadTask(
            id: id, type: .bt, username: "", title: title ?? "Title \(id)", size: 1000, status: status,
            statusExtra: TaskStatusExtra(errorDetail: error),
            additional: TaskAdditional(transfer: TaskTransfer(
                sizeDownloaded: downloaded, speedDownload: down, speedUpload: up
            ))
        )
    }
}
