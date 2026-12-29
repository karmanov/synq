import ActivityKit

/// Data of the Live Activity, shared by the app and the widget extension.
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
        var progress: Double
        var otherCount: Int
        /// Lets the app keep following these downloads after a relaunch.
        var trackedIDs: [String]
    }
}
