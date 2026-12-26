import Foundation

public protocol SynologyClientProtocol: Sendable {
    func authenticate() async throws
    func logout() async
    func listTasks() async throws -> [DownloadTask]
    func getTaskDetail(id: String) async throws -> DownloadTask
    func createTask(uri: String, destination: String?) async throws
    func createTask(fileData: Data, filename: String, destination: String?) async throws
    func pauseTasks(ids: [String]) async throws
    func resumeTasks(ids: [String]) async throws
    func deleteTasks(ids: [String], forceComplete: Bool) async throws
    func listFolders(in folder: RemoteFolder?) async throws -> [RemoteFolder]
    func getStatistics() async throws -> DownloadStatistic
    func getInfo() async throws -> DownloadStationInfo
    func getConfig() async throws -> DownloadStationConfig
    func setServerConfig(btMaxDownload: Int?, btMaxUpload: Int?, defaultDestination: String?) async throws
}

public actor SynologyClient: SynologyClientProtocol {
    private enum APIName {
        static let info = "SYNO.API.Info"
        static let auth = "SYNO.API.Auth"
        static let task = "SYNO.DownloadStation.Task"
        static let task2 = "SYNO.DownloadStation2.Task"
        static let fileList = "SYNO.FileStation.List"
        static let statistic = "SYNO.DownloadStation.Statistic"
        static let dsInfo = "SYNO.DownloadStation.Info"
    }

    private let profile: ServerProfile
    private let credentialStore: CredentialStore
    private let session: URLSession

    private var sid: String?
    private var apiRegistry: [String: APIInfoEntry] = [:]

    /// Pass each client its own session. An open connection skips the certificate check, so sharing a session
    /// would let one server entry use a certificate that was confirmed only for another.
    public init(
        profile: ServerProfile,
        credentialStore: CredentialStore,
        session: URLSession
    ) {
        self.profile = profile
        self.credentialStore = credentialStore
        self.session = session
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - Authentication

    public func authenticate() async throws {
        guard let baseURL = profile.normalizedBaseURL else {
            throw SynologyError.invalidServerURL
        }
        guard let password = try credentialStore.loadPassword(for: profile.id), !password.isEmpty else {
            throw SynologyError.missingCredentials
        }

        if apiRegistry.isEmpty {
            do {
                try await fetchAPIInfo(baseURL: baseURL)
            } catch let error as SynologyError {
                // Other discovery failures fall back to the default paths.
                if case .untrustedCertificate = error { throw error }
            }
        }

        let authEndpoint = endpoint(for: APIName.auth, defaultPath: "entry.cgi", preferredMaxVersion: 7)
        let params: [String: String] = [
            "api": APIName.auth,
            "version": "\(authEndpoint.version)",
            "method": "login",
            "account": profile.username,
            "passwd": password,
            "session": "DownloadStation",
            "format": "sid"
        ]

        let data = try await sendFormPOST(baseURL: baseURL, path: authEndpoint.path, params: params)
        let response = try decode(SynologyResponse<AuthLoginData>.self, from: data)
        guard response.success, let loginData = response.data else {
            throw SynologyError.apiError(code: response.error?.code ?? 100, context: APIName.auth)
        }
        self.sid = loginData.sid
    }

    public func logout() async {
        guard let sid, let baseURL = profile.normalizedBaseURL else {
            self.sid = nil
            return
        }
        let authEndpoint = endpoint(for: APIName.auth, defaultPath: "entry.cgi", preferredMaxVersion: 6)
        let params: [String: String] = [
            "api": APIName.auth,
            "version": "\(min(authEndpoint.version, 6))",
            "method": "logout",
            "session": "DownloadStation",
            "_sid": sid
        ]
        _ = try? await sendFormPOST(baseURL: baseURL, path: authEndpoint.path, params: params)
        self.sid = nil
    }

    // MARK: - Tasks

    public func listTasks() async throws -> [DownloadTask] {
        try await withAuthenticatedSession { baseURL, sid in
            let taskEndpoint = self.endpoint(for: APIName.task, defaultPath: "DownloadStation/task.cgi", preferredMaxVersion: 1)
            let params: [String: String] = [
                "api": APIName.task,
                "version": "\(taskEndpoint.version)",
                "method": "list",
                "additional": "detail,transfer,file,tracker,peer",
                "_sid": sid
            ]
            let data = try await self.sendGET(baseURL: baseURL, path: taskEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<TaskListData>.self, from: data)
            guard response.success, let payload = response.data else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "task.list")
            }
            return payload.tasks
        }
    }

    public func getTaskDetail(id: String) async throws -> DownloadTask {
        try await withAuthenticatedSession { baseURL, sid in
            let taskEndpoint = self.endpoint(for: APIName.task, defaultPath: "DownloadStation/task.cgi", preferredMaxVersion: 1)
            let params: [String: String] = [
                "api": APIName.task,
                "version": "\(taskEndpoint.version)",
                "method": "getinfo",
                "id": id,
                "additional": "detail,transfer,file,tracker,peer",
                "_sid": sid
            ]
            let data = try await self.sendGET(baseURL: baseURL, path: taskEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<TaskListData>.self, from: data)
            guard response.success, let task = response.data?.tasks.first else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "task.getinfo")
            }
            return task
        }
    }

    public func createTask(uri: String, destination: String? = nil) async throws {
        let trimmedURI = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURI.isEmpty else {
            throw SynologyError.apiError(code: 101, context: "task.create")
        }

        try await withAuthenticatedSession { baseURL, sid in
            let taskEndpoint = self.endpoint(for: APIName.task, defaultPath: "DownloadStation/task.cgi", preferredMaxVersion: 1)
            var params: [String: String] = [
                "api": APIName.task,
                "version": "\(taskEndpoint.version)",
                "method": "create",
                "uri": trimmedURI,
                "_sid": sid
            ]
            if let destination, !destination.isEmpty {
                params["destination"] = destination
            }
            let data = try await self.sendFormPOST(baseURL: baseURL, path: taskEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<EmptyData>.self, from: data)
            guard response.success else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "task.create")
            }
        }
    }

    public func createTask(fileData: Data, filename: String, destination: String? = nil) async throws {
        let destination = destination ?? ""
        try await withAuthenticatedSession { baseURL, sid in
            if self.apiRegistry.isEmpty {
                // Discovery failed at sign-in, and the choice below depends on it.
                try? await self.fetchAPIInfo(baseURL: baseURL)
            }
            // Current versions of Download Station reject uploads to the older API with code 101.
            let usesTask2 = self.apiRegistry[APIName.task2] != nil
            let api = usesTask2 ? APIName.task2 : APIName.task
            let endpoint = usesTask2
                ? self.endpoint(for: api, defaultPath: "entry.cgi", preferredMaxVersion: 2)
                : self.endpoint(for: api, defaultPath: "DownloadStation/task.cgi", preferredMaxVersion: 1)

            // DSM expects these three first and the file last.
            var fields = [("api", api), ("method", "create"), ("version", "\(endpoint.version)")]
            if usesTask2 {
                fields += [
                    ("type", Self.jsonString("file")),
                    ("file", #"["torrent"]"#),
                    // An empty destination means the default folder.
                    ("destination", Self.jsonString(destination)),
                    ("create_list", "false")
                ]
            } else if !destination.isEmpty {
                fields.append(("destination", destination))
            }
            fields.append(("_sid", sid))

            let data = try await self.sendMultipartPOST(
                baseURL: baseURL,
                path: endpoint.path,
                sid: sid,
                fields: fields,
                fileFieldName: usesTask2 ? "torrent" : "file",
                filename: filename,
                fileData: fileData
            )
            let response = try self.decode(SynologyResponse<EmptyData>.self, from: data)
            guard response.success else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "task.create.file")
            }
        }
    }

    // MARK: - Folders

    /// Lists the subfolders of `folder`, or the writable shared folders if it is `nil`.
    public func listFolders(in folder: RemoteFolder?) async throws -> [RemoteFolder] {
        try await withAuthenticatedSession { baseURL, sid in
            let endpoint = self.endpoint(for: APIName.fileList, defaultPath: "entry.cgi", preferredMaxVersion: 2)
            var params = [
                "api": APIName.fileList,
                "version": "\(endpoint.version)",
                "_sid": sid
            ]
            if let folder {
                params["method"] = "list"
                params["folder_path"] = Self.jsonString(folder.path)
                params["filetype"] = Self.jsonString("dir")
            } else {
                params["method"] = "list_share"
                params["onlywritable"] = "true"
            }
            let data = try await self.sendGET(baseURL: baseURL, path: endpoint.path, params: params)
            let response = try self.decode(SynologyResponse<FolderListData>.self, from: data)
            guard response.success, let folders = response.data?.folders else {
                let code = response.error?.code ?? 100
                // File Station gives codes from 400 its own meanings.
                throw code >= 400
                    ? SynologyError.folderError(code: code)
                    : SynologyError.apiError(code: code, context: "folder.list")
            }
            return folders
        }
    }

    public func pauseTasks(ids: [String]) async throws {
        try await performTaskBatchAction(method: "pause", ids: ids, extraParams: [:])
    }

    public func resumeTasks(ids: [String]) async throws {
        try await performTaskBatchAction(method: "resume", ids: ids, extraParams: [:])
    }

    public func deleteTasks(ids: [String], forceComplete: Bool = false) async throws {
        try await performTaskBatchAction(
            method: "delete",
            ids: ids,
            extraParams: ["force_complete": forceComplete ? "true" : "false"]
        )
    }

    // MARK: - Statistics & Info

    public func getStatistics() async throws -> DownloadStatistic {
        try await withAuthenticatedSession { baseURL, sid in
            let statEndpoint = self.endpoint(for: APIName.statistic, defaultPath: "DownloadStation/statistic.cgi", preferredMaxVersion: 1)
            let params: [String: String] = [
                "api": APIName.statistic,
                "version": "\(statEndpoint.version)",
                "method": "getinfo",
                "_sid": sid
            ]
            let data = try await self.sendGET(baseURL: baseURL, path: statEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<DownloadStatistic>.self, from: data)
            guard response.success, let stat = response.data else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "statistic.getinfo")
            }
            return stat
        }
    }

    public func getInfo() async throws -> DownloadStationInfo {
        try await withAuthenticatedSession { baseURL, sid in
            let infoEndpoint = self.endpoint(for: APIName.dsInfo, defaultPath: "DownloadStation/info.cgi", preferredMaxVersion: 2)
            let params: [String: String] = [
                "api": APIName.dsInfo,
                "version": "\(infoEndpoint.version)",
                "method": "getinfo",
                "_sid": sid
            ]
            let data = try await self.sendGET(baseURL: baseURL, path: infoEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<DownloadStationInfo>.self, from: data)
            guard response.success, let info = response.data else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "dsinfo.getinfo")
            }
            return info
        }
    }

    public func getConfig() async throws -> DownloadStationConfig {
        try await withAuthenticatedSession { baseURL, sid in
            let infoEndpoint = self.endpoint(for: APIName.dsInfo, defaultPath: "DownloadStation/info.cgi", preferredMaxVersion: 2)
            let params: [String: String] = [
                "api": APIName.dsInfo,
                "version": "\(infoEndpoint.version)",
                "method": "getconfig",
                "_sid": sid
            ]
            let data = try await self.sendGET(baseURL: baseURL, path: infoEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<DownloadStationConfig>.self, from: data)
            guard response.success, let config = response.data else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "dsinfo.getconfig")
            }
            return config
        }
    }

    public func setServerConfig(btMaxDownload: Int?, btMaxUpload: Int?, defaultDestination: String?) async throws {
        try await withAuthenticatedSession { baseURL, sid in
            let infoEndpoint = self.endpoint(for: APIName.dsInfo, defaultPath: "DownloadStation/info.cgi", preferredMaxVersion: 2)
            var params: [String: String] = [
                "api": APIName.dsInfo,
                "version": "\(infoEndpoint.version)",
                "method": "setserverconfig",
                "_sid": sid
            ]
            if let btMaxDownload {
                params["bt_max_download"] = "\(btMaxDownload)"
            }
            if let btMaxUpload {
                params["bt_max_upload"] = "\(btMaxUpload)"
            }
            if let defaultDestination {
                params["default_destination"] = defaultDestination
            }
            let data = try await self.sendFormPOST(baseURL: baseURL, path: infoEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<EmptyData>.self, from: data)
            guard response.success else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "dsinfo.setserverconfig")
            }
        }
    }

    // MARK: - Private Helpers

    private func performTaskBatchAction(
        method: String,
        ids: [String],
        extraParams: [String: String]
    ) async throws {
        guard !ids.isEmpty else { return }
        try await withAuthenticatedSession { baseURL, sid in
            let taskEndpoint = self.endpoint(for: APIName.task, defaultPath: "DownloadStation/task.cgi", preferredMaxVersion: 1)
            var params: [String: String] = [
                "api": APIName.task,
                "version": "\(taskEndpoint.version)",
                "method": method,
                "id": ids.joined(separator: ","),
                "_sid": sid
            ]
            for (key, value) in extraParams {
                params[key] = value
            }

            let data = try await self.sendFormPOST(baseURL: baseURL, path: taskEndpoint.path, params: params)
            let response = try self.decode(SynologyResponse<[TaskActionResult]>.self, from: data)
            guard response.success else {
                throw SynologyError.apiError(code: response.error?.code ?? 100, context: "task.\(method)")
            }
            if let results = response.data {
                let failures = results.filter { $0.error != 0 }
                if let firstFailure = failures.first {
                    throw SynologyError.partialTaskFailure(
                        failedIDs: failures.map(\.id),
                        code: firstFailure.error
                    )
                }
            }
        }
    }

    private func withAuthenticatedSession<T>(
        _ operation: (URL, String) async throws -> T
    ) async throws -> T {
        guard let baseURL = profile.normalizedBaseURL else {
            throw SynologyError.invalidServerURL
        }
        if sid == nil {
            try await authenticate()
        }
        guard let currentSID = sid else {
            throw SynologyError.notAuthenticated
        }

        do {
            return try await operation(baseURL, currentSID)
        } catch let error as SynologyError where error.isSessionExpired {
            self.sid = nil
            try await authenticate()
            guard let refreshedSID = self.sid else {
                throw SynologyError.notAuthenticated
            }
            return try await operation(baseURL, refreshedSID)
        }
    }

    private func fetchAPIInfo(baseURL: URL) async throws {
        let params: [String: String] = [
            "api": APIName.info,
            "version": "1",
            "method": "query",
            "query": [
                APIName.auth,
                APIName.task,
                APIName.task2,
                APIName.fileList,
                APIName.statistic,
                APIName.dsInfo
            ].joined(separator: ",")
        ]
        let data = try await sendGET(baseURL: baseURL, path: "query.cgi", params: params)
        let response = try decode(SynologyResponse<[String: APIInfoEntry]>.self, from: data)
        if response.success, let entries = response.data {
            self.apiRegistry = entries
        }
    }

    private func endpoint(
        for api: String,
        defaultPath: String,
        preferredMaxVersion: Int
    ) -> (path: String, version: Int) {
        if let entry = apiRegistry[api] {
            let clamped = min(max(entry.minVersion, preferredMaxVersion), entry.maxVersion)
            return (entry.path, clamped)
        }
        return (defaultPath, preferredMaxVersion)
    }

    private func sendGET(baseURL: URL, path: String, params: [String: String]) async throws -> Data {
        var components = URLComponents(url: webAPIURL(baseURL: baseURL, path: path), resolvingAgainstBaseURL: false)
        components?.percentEncodedQuery = Self.formEncoded(params)
        guard let url = components?.url else {
            throw SynologyError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        return try await execute(request)
    }

    private func sendFormPOST(baseURL: URL, path: String, params: [String: String]) async throws -> Data {
        var request = URLRequest(url: webAPIURL(baseURL: baseURL, path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        request.httpBody = Self.formEncoded(params)?.data(using: .utf8)

        return try await execute(request)
    }

    private func sendMultipartPOST(
        baseURL: URL,
        path: String,
        sid: String,
        fields: [(name: String, value: String)],
        fileFieldName: String,
        filename: String,
        fileData: Data
    ) async throws -> Data {
        let boundary = "Boundary-\(UUID().uuidString)"
        var components = URLComponents(url: webAPIURL(baseURL: baseURL, path: path), resolvingAgainstBaseURL: false)
        components?.percentEncodedQuery = Self.formEncoded(["_sid": sid])
        guard let url = components?.url else {
            throw SynologyError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        let sanitizedFilename = filename.replacingOccurrences(of: "\"", with: "_")
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(sanitizedFilename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body
        return try await execute(request)
    }

    private static func formEncoded(_ params: [String: String]) -> String? {
        var components = URLComponents()
        components.queryItems = params
            .sorted(by: { $0.key < $1.key })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" as it is, but servers read it as a space.
        return components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }

    private func webAPIURL(baseURL: URL, path: String) -> URL {
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return baseURL
            .appendingPathComponent("webapi")
            .appendingPathComponent(cleanPath)
    }

    private func execute(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        let trustDelegate = ServerTrustDelegate(trustedFingerprint: profile.trustedCertificateFingerprint)
        do {
            (data, response) = try await session.data(for: request, delegate: trustDelegate)
        } catch {
            if let rejectionError = trustDelegate.rejectionError { throw rejectionError }
            throw SynologyError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SynologyError.invalidResponse
        }
        return data
    }

    /// Newer DSM APIs expect string parameters as JSON, including the quotes.
    private static func jsonString(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    private nonisolated func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SynologyError.decodingError(error.localizedDescription)
        }
    }
}
