import Foundation

// MARK: - API Envelope

public struct SynologyResponse<T: Decodable & Sendable>: Decodable, Sendable {
    public let success: Bool
    public let data: T?
    public let error: SynologyAPIErrorPayload?
}

public struct SynologyAPIErrorPayload: Decodable, Sendable {
    public let code: Int
}

public struct EmptyData: Decodable, Sendable {}

// MARK: - SYNO.API.Info

public struct APIInfoEntry: Decodable, Sendable {
    public let path: String
    public let minVersion: Int
    public let maxVersion: Int
}

// MARK: - SYNO.API.Auth

public struct AuthLoginData: Decodable, Sendable {
    public let sid: String
}

// MARK: - SYNO.DownloadStation.Task

public struct TaskListData: Decodable, Sendable {
    public let total: Int
    public let offset: Int
    public let tasks: [DownloadTask]
}

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case waiting
    case downloading
    case paused
    case finishing
    case finished
    case hashChecking = "hash_checking"
    case seeding
    case filehostingWaiting = "filehosting_waiting"
    case extracting
    case error
    case unknown

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = TaskStatus(rawValue: raw) ?? .unknown
    }

    public var displayName: String {
        switch self {
        case .waiting: "Waiting"
        case .downloading: "Downloading"
        case .paused: "Paused"
        case .finishing: "Finishing"
        case .finished: "Completed"
        case .hashChecking: "Checking"
        case .seeding: "Seeding"
        case .filehostingWaiting: "Waiting (Host)"
        case .extracting: "Extracting"
        case .error: "Error"
        case .unknown: "Unknown"
        }
    }

    public var isActive: Bool {
        switch self {
        case .downloading, .seeding, .finishing, .hashChecking, .extracting, .waiting, .filehostingWaiting:
            true
        case .paused, .finished, .error, .unknown:
            false
        }
    }

    /// Active, with the download itself still unfinished.
    public var isInProgress: Bool { isActive && self != .seeding }

    public var canPause: Bool {
        switch self {
        case .downloading, .seeding, .waiting, .filehostingWaiting, .hashChecking:
            true
        default:
            false
        }
    }

    public var canResume: Bool {
        switch self {
        case .paused, .error:
            true
        default:
            false
        }
    }
}

public enum TaskType: String, Codable, Sendable {
    case bt
    case nzb
    case http
    case https
    case ftp
    case emule
    case unknown

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self).lowercased()
        self = TaskType(rawValue: raw) ?? .unknown
    }

    public var displayName: String {
        switch self {
        case .bt: "BitTorrent"
        case .nzb: "NZB"
        case .http: "HTTP"
        case .https: "HTTPS"
        case .ftp: "FTP"
        case .emule: "eMule"
        case .unknown: "Other"
        }
    }
}

public struct DownloadTask: Identifiable, Decodable, Hashable, Sendable {
    public let id: String
    public let type: TaskType
    public let username: String
    public let title: String
    public let size: Int64
    public let status: TaskStatus
    public let statusExtra: TaskStatusExtra?
    public let additional: TaskAdditional?

    enum CodingKeys: String, CodingKey {
        case id, type, username, title, size, status
        case statusExtra = "status_extra"
        case additional
    }

    public init(
        id: String,
        type: TaskType,
        username: String,
        title: String,
        size: Int64,
        status: TaskStatus,
        statusExtra: TaskStatusExtra? = nil,
        additional: TaskAdditional? = nil
    ) {
        self.id = id
        self.type = type
        self.username = username
        self.title = title
        self.size = size
        self.status = status
        self.statusExtra = statusExtra
        self.additional = additional
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.type = try container.decodeIfPresent(TaskType.self, forKey: .type) ?? .unknown
        self.username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.title = try container.decode(String.self, forKey: .title)
        self.size = try container.decodeLossyInt64IfPresent(forKey: .size) ?? 0
        self.status = try container.decodeIfPresent(TaskStatus.self, forKey: .status) ?? .unknown
        self.statusExtra = try container.decodeIfPresent(TaskStatusExtra.self, forKey: .statusExtra)
        self.additional = try container.decodeIfPresent(TaskAdditional.self, forKey: .additional)
    }

    // MARK: - Computed Metrics

    public var downloadedBytes: Int64 {
        additional?.transfer?.sizeDownloaded ?? 0
    }

    public var uploadedBytes: Int64 {
        additional?.transfer?.sizeUploaded ?? 0
    }

    public var downloadSpeed: Int64 {
        additional?.transfer?.speedDownload ?? 0
    }

    public var uploadSpeed: Int64 {
        additional?.transfer?.speedUpload ?? 0
    }

    public var progress: Double {
        if status == .finished || status == .seeding {
            return 1.0
        }
        guard size > 0 else { return 0.0 }
        return min(max(Double(downloadedBytes) / Double(size), 0.0), 1.0)
    }

    public var etaSeconds: TimeInterval? {
        guard status == .downloading, downloadSpeed > 0, size > downloadedBytes else {
            return nil
        }
        return TimeInterval(size - downloadedBytes) / TimeInterval(downloadSpeed)
    }

    public var ratio: Double? {
        guard downloadedBytes > 0 else { return nil }
        return Double(uploadedBytes) / Double(downloadedBytes)
    }
}

public struct TaskStatusExtra: Decodable, Hashable, Sendable {
    public let errorDetail: String?
    public let unzipProgress: Int?

    enum CodingKeys: String, CodingKey {
        case errorDetail = "error_detail"
        case unzipProgress = "unzip_progress"
    }

    public init(errorDetail: String? = nil, unzipProgress: Int? = nil) {
        self.errorDetail = errorDetail
        self.unzipProgress = unzipProgress
    }

    /// Readable text for `errorDetail`. Codes are listed in Appendix B of the
    /// Synology Download Station Web API guide.
    public var errorMessage: String? {
        guard let errorDetail, !errorDetail.isEmpty else { return nil }
        return switch errorDetail {
        case "broken_link": "Broken link"
        case "destination_not_exist": "Destination folder does not exist"
        case "destination_denied": "No permission to write to destination"
        case "disk_full": "Disk is full"
        case "quota_reached": "Storage quota reached"
        case "timeout": "Connection timed out"
        case "exceed_max_file_system_size": "File is too large for the file system"
        case "exceed_max_destination_size": "File is too large for the destination"
        case "exceed_max_temp_size": "File is too large for temporary storage"
        case "encrypted_name_too_long": "File name is too long for an encrypted folder"
        case "name_too_long": "File name is too long"
        case "torrent_duplicate": "Torrent already added"
        case "file_not_exist": "File does not exist"
        case "required_premium_account": "Premium account required"
        case "not_supported_type": "Unsupported download type"
        case "try_it_later": "Unavailable, try again later"
        case "task_encryption": "Task is encrypted"
        case "missing_python": "Python is not installed on the NAS"
        case "private_video": "Video is private"
        case "ftp_encryption_not_supported_type": "Unsupported FTP encryption"
        case "extract_failed": "Extraction failed"
        case "extract_failed_wrong_password": "Extraction failed: wrong password"
        case "extract_failed_invalid_archive": "Extraction failed: invalid archive"
        case "extract_failed_quota_reached": "Extraction failed: storage quota reached"
        case "extract_failed_disk_full": "Extraction failed: disk is full"
        case "unknown": "Unknown error"
        default: errorDetail.replacingOccurrences(of: "_", with: " ")
        }
    }
}

public struct TaskAdditional: Decodable, Hashable, Sendable {
    public let detail: TaskDetail?
    public let transfer: TaskTransfer?
    public let file: [TaskFile]?
    public let tracker: [TaskTracker]?
    public let peer: [TaskPeer]?

    public init(
        detail: TaskDetail? = nil,
        transfer: TaskTransfer? = nil,
        file: [TaskFile]? = nil,
        tracker: [TaskTracker]? = nil,
        peer: [TaskPeer]? = nil
    ) {
        self.detail = detail
        self.transfer = transfer
        self.file = file
        self.tracker = tracker
        self.peer = peer
    }
}

public struct TaskDetail: Decodable, Hashable, Sendable {
    public let destination: String?
    public let uri: String?
    public let createTime: Int?
    public let startedTime: Int?
    public let completedTime: Int?
    public let priority: String?
    public let totalPeers: Int?
    public let connectedSeeders: Int?
    public let connectedLeechers: Int?
    public let waitingSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case destination, uri, priority
        case createTime = "create_time"
        case startedTime = "started_time"
        case completedTime = "completed_time"
        case totalPeers = "total_peers"
        case connectedSeeders = "connected_seeders"
        case connectedLeechers = "connected_leechers"
        case waitingSeconds = "waiting_seconds"
    }

    public init(
        destination: String? = nil,
        uri: String? = nil,
        createTime: Int? = nil,
        startedTime: Int? = nil,
        completedTime: Int? = nil,
        priority: String? = nil,
        totalPeers: Int? = nil,
        connectedSeeders: Int? = nil,
        connectedLeechers: Int? = nil,
        waitingSeconds: Int? = nil
    ) {
        self.destination = destination
        self.uri = uri
        self.createTime = createTime
        self.startedTime = startedTime
        self.completedTime = completedTime
        self.priority = priority
        self.totalPeers = totalPeers
        self.connectedSeeders = connectedSeeders
        self.connectedLeechers = connectedLeechers
        self.waitingSeconds = waitingSeconds
    }
}

public struct TaskTransfer: Decodable, Hashable, Sendable {
    public let sizeDownloaded: Int64
    public let sizeUploaded: Int64
    public let speedDownload: Int64
    public let speedUpload: Int64

    enum CodingKeys: String, CodingKey {
        case sizeDownloaded = "size_downloaded"
        case sizeUploaded = "size_uploaded"
        case speedDownload = "speed_download"
        case speedUpload = "speed_upload"
    }

    public init(
        sizeDownloaded: Int64 = 0,
        sizeUploaded: Int64 = 0,
        speedDownload: Int64 = 0,
        speedUpload: Int64 = 0
    ) {
        self.sizeDownloaded = sizeDownloaded
        self.sizeUploaded = sizeUploaded
        self.speedDownload = speedDownload
        self.speedUpload = speedUpload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sizeDownloaded = try container.decodeLossyInt64IfPresent(forKey: .sizeDownloaded) ?? 0
        self.sizeUploaded = try container.decodeLossyInt64IfPresent(forKey: .sizeUploaded) ?? 0
        self.speedDownload = try container.decodeLossyInt64IfPresent(forKey: .speedDownload) ?? 0
        self.speedUpload = try container.decodeLossyInt64IfPresent(forKey: .speedUpload) ?? 0
    }
}

public struct TaskFile: Identifiable, Decodable, Hashable, Sendable {
    public var id: String { filename }
    public let filename: String
    public let size: Int64
    public let sizeDownloaded: Int64
    public let priority: String?
    public let wanted: Bool?

    enum CodingKeys: String, CodingKey {
        case filename, size, priority, wanted
        case sizeDownloaded = "size_downloaded"
    }

    public init(
        filename: String,
        size: Int64,
        sizeDownloaded: Int64 = 0,
        priority: String? = nil,
        wanted: Bool? = nil
    ) {
        self.filename = filename
        self.size = size
        self.sizeDownloaded = sizeDownloaded
        self.priority = priority
        self.wanted = wanted
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.filename = try container.decode(String.self, forKey: .filename)
        self.size = try container.decodeLossyInt64IfPresent(forKey: .size) ?? 0
        self.sizeDownloaded = try container.decodeLossyInt64IfPresent(forKey: .sizeDownloaded) ?? 0
        self.priority = try container.decodeIfPresent(String.self, forKey: .priority)
        self.wanted = try container.decodeIfPresent(Bool.self, forKey: .wanted)
    }

    public var progress: Double {
        guard size > 0 else { return 0 }
        return min(max(Double(sizeDownloaded) / Double(size), 0.0), 1.0)
    }
}

public struct TaskTracker: Identifiable, Decodable, Hashable, Sendable {
    public var id: String { url }
    public let url: String
    public let status: String?
    public let updateTimer: Int?
    public let seeds: Int?
    public let peers: Int?

    enum CodingKeys: String, CodingKey {
        case url, status, seeds, peers
        case updateTimer = "update_timer"
    }

    public init(
        url: String,
        status: String? = nil,
        updateTimer: Int? = nil,
        seeds: Int? = nil,
        peers: Int? = nil
    ) {
        self.url = url
        self.status = status
        self.updateTimer = updateTimer
        self.seeds = seeds
        self.peers = peers
    }
}

public struct TaskPeer: Identifiable, Decodable, Hashable, Sendable {
    public var id: String { address }
    public let address: String
    public let agent: String?
    public let progress: Double?
    public let speedDownload: Int64
    public let speedUpload: Int64

    enum CodingKeys: String, CodingKey {
        case address, agent, progress
        case speedDownload = "speed_download"
        case speedUpload = "speed_upload"
    }

    public init(
        address: String,
        agent: String? = nil,
        progress: Double? = nil,
        speedDownload: Int64 = 0,
        speedUpload: Int64 = 0
    ) {
        self.address = address
        self.agent = agent
        self.progress = progress
        self.speedDownload = speedDownload
        self.speedUpload = speedUpload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.address = try container.decode(String.self, forKey: .address)
        self.agent = try container.decodeIfPresent(String.self, forKey: .agent)
        self.progress = try container.decodeIfPresent(Double.self, forKey: .progress)
        self.speedDownload = try container.decodeLossyInt64IfPresent(forKey: .speedDownload) ?? 0
        self.speedUpload = try container.decodeLossyInt64IfPresent(forKey: .speedUpload) ?? 0
    }
}

public struct TaskActionResult: Decodable, Sendable {
    public let id: String
    public let error: Int
}

// MARK: - SYNO.DownloadStation.Statistic

public struct DownloadStatistic: Decodable, Equatable, Sendable {
    public let speedDownload: Int64
    public let speedUpload: Int64
    public let emuleSpeedDownload: Int64
    public let emuleSpeedUpload: Int64

    enum CodingKeys: String, CodingKey {
        case speedDownload = "speed_download"
        case speedUpload = "speed_upload"
        case emuleSpeedDownload = "emule_speed_download"
        case emuleSpeedUpload = "emule_speed_upload"
    }

    public init(
        speedDownload: Int64 = 0,
        speedUpload: Int64 = 0,
        emuleSpeedDownload: Int64 = 0,
        emuleSpeedUpload: Int64 = 0
    ) {
        self.speedDownload = speedDownload
        self.speedUpload = speedUpload
        self.emuleSpeedDownload = emuleSpeedDownload
        self.emuleSpeedUpload = emuleSpeedUpload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.speedDownload = try container.decodeLossyInt64IfPresent(forKey: .speedDownload) ?? 0
        self.speedUpload = try container.decodeLossyInt64IfPresent(forKey: .speedUpload) ?? 0
        self.emuleSpeedDownload = try container.decodeLossyInt64IfPresent(forKey: .emuleSpeedDownload) ?? 0
        self.emuleSpeedUpload = try container.decodeLossyInt64IfPresent(forKey: .emuleSpeedUpload) ?? 0
    }

    public static let zero = DownloadStatistic()
}

// MARK: - SYNO.DownloadStation.Info

public struct DownloadStationInfo: Decodable, Equatable, Sendable {
    public let version: Int?
    public let versionString: String?
    public let isManager: Bool?

    enum CodingKeys: String, CodingKey {
        case version
        case versionString = "version_string"
        case isManager = "is_manager"
    }
}

public struct DownloadStationConfig: Decodable, Equatable, Sendable {
    public let btMaxDownload: Int?
    public let btMaxUpload: Int?
    public let defaultDestination: String?

    enum CodingKeys: String, CodingKey {
        case btMaxDownload = "bt_max_download"
        case btMaxUpload = "bt_max_upload"
        case defaultDestination = "default_destination"
    }
}

// MARK: - SYNO.FileStation.List

public struct RemoteFolder: Decodable, Hashable, Identifiable, Sendable {
    public let name: String
    /// The File Station path, such as "/media/Movies".
    public let path: String

    public var id: String { path }

    /// Download Station expects the path without the leading slash.
    public var downloadDestination: String { String(path.drop(while: { $0 == "/" })) }

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

struct FolderListData: Decodable, Sendable {
    let shares: [RemoteFolder]?
    let files: [RemoteFolder]?

    var folders: [RemoteFolder]? { shares ?? files }
}

// MARK: - Decoding Helpers

private extension KeyedDecodingContainer {
    func decodeLossyInt64IfPresent(forKey key: Key) throws -> Int64? {
        if let intValue = try? decodeIfPresent(Int64.self, forKey: key) {
            return intValue
        }
        if let stringValue = try? decodeIfPresent(String.self, forKey: key),
           let parsed = Int64(stringValue) {
            return parsed
        }
        return nil
    }
}
