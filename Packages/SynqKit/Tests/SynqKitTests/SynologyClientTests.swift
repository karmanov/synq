import Foundation
import os
import Testing
@testable import SynqKit

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("SynologyClient Networking", .serialized)
struct SynologyClientTests {
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func okResponse(url: URL, json: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, Data(json.utf8))
    }

    @Test("Authenticates, lists tasks, and re-authenticates on expired session")
    func listTasksWithSessionRefresh() async throws {
        let profile = ServerProfile(
            name: "Home NAS",
            baseURLString: "https://nas.local:5001",
            username: "admin"
        )
        let store = SyncInMemoryCredentialStore(initial: [profile.id: "secret"])
        let client = SynologyClient(profile: profile, credentialStore: store, session: makeSession())

        let counters = OSAllocatedUnfairLock(initialState: (loginCount: 0, taskListCalls: 0))

        MockURLProtocol.handler = { request in
            let url = request.url!
            let path = url.path

            if path.hasSuffix("query.cgi") {
                return okResponse(url: url, json: """
                {
                  "success": true,
                  "data": {
                    "SYNO.API.Auth": { "path": "entry.cgi", "minVersion": 1, "maxVersion": 7 },
                    "SYNO.DownloadStation.Task": { "path": "DownloadStation/task.cgi", "minVersion": 1, "maxVersion": 1 }
                  }
                }
                """)
            }

            if path.hasSuffix("entry.cgi") {
                let count = counters.withLock { state in
                    state.loginCount += 1
                    return state.loginCount
                }
                return okResponse(url: url, json: """
                { "success": true, "data": { "sid": "sid_\(count)" } }
                """)
            }

            if path.hasSuffix("DownloadStation/task.cgi") {
                let attempt = counters.withLock { state in
                    state.taskListCalls += 1
                    return state.taskListCalls
                }
                if attempt == 1 {
                    return okResponse(url: url, json: """
                    { "success": false, "error": { "code": 119 } }
                    """)
                }
                return okResponse(url: url, json: """
                {
                  "success": true,
                  "data": {
                    "total": 1,
                    "offset": 0,
                    "tasks": [
                      {
                        "id": "dbid_1",
                        "type": "bt",
                        "username": "admin",
                        "title": "Test ISO",
                        "size": 1024,
                        "status": "downloading"
                      }
                    ]
                  }
                }
                """)
            }

            throw URLError(.unsupportedURL)
        }

        let tasks = try await client.listTasks()
        #expect(tasks.count == 1)
        #expect(tasks.first?.id == "dbid_1")
        #expect(counters.withLock { $0.loginCount } == 2)
    }

    private func readBody(from request: URLRequest) -> String {
        if let body = request.httpBody {
            return String(data: body, encoding: .utf8) ?? ""
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: 1024)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @Test("Creates URI task, pauses, resumes, and deletes tasks")
    func taskLifecycleActions() async throws {
        let profile = ServerProfile(
            name: "Home NAS",
            baseURLString: "https://nas.local:5001",
            username: "admin"
        )
        let store = SyncInMemoryCredentialStore(initial: [profile.id: "secret"])
        let client = SynologyClient(profile: profile, credentialStore: store, session: makeSession())

        MockURLProtocol.handler = { request in
            let url = request.url!
            let bodyString = readBody(from: request)

            if url.path.hasSuffix("query.cgi") {
                return okResponse(url: url, json: #"{"success":true,"data":{}}"#)
            }
            if url.path.hasSuffix("entry.cgi") {
                return okResponse(url: url, json: #"{"success":true,"data":{"sid":"sid_ok"}}"#)
            }
            if bodyString.contains("method=create") {
                #expect(bodyString.contains("magnet"))
                return okResponse(url: url, json: #"{"success":true}"#)
            }
            if bodyString.contains("method=pause") || bodyString.contains("method=resume") || bodyString.contains("method=delete") {
                return okResponse(url: url, json: #"{"success":true,"data":[{"id":"dbid_1","error":0}]}"#)
            }
            throw URLError(.badServerResponse)
        }

        try await client.createTask(uri: "magnet:?xt=urn:btih:test", destination: "downloads")
        try await client.pauseTasks(ids: ["dbid_1"])
        try await client.resumeTasks(ids: ["dbid_1"])
        try await client.deleteTasks(ids: ["dbid_1"], forceComplete: false)
    }

    @Test("Uploads a torrent through the current Download Station API")
    func torrentUpload() async throws {
        let body = try await uploadBody(
            apiInfo: #"{"SYNO.DownloadStation2.Task":{"path":"entry.cgi","minVersion":1,"maxVersion":2}}"#,
            expectedPath: "/webapi/entry.cgi"
        )

        let expected = [
            ("api", "SYNO.DownloadStation2.Task"),
            ("method", "create"),
            ("version", "2"),
            ("type", #""file""#),
            ("file", #"["torrent"]"#),
            ("destination", #""media/My \"Été\" Movies""#),
            ("create_list", "false"),
            ("_sid", "sid+ok")
        ].map { "Content-Disposition: form-data; name=\"\($0)\"\r\n\r\n\($1)\r\n" }
        var remainder = body[...]
        for field in expected {
            let range = try #require(remainder.range(of: field), "Missing or out of order: \(field)")
            remainder = remainder[range.upperBound...]
        }
        #expect(remainder.contains(#"name="torrent"; filename="a.torrent""#))
        #expect(remainder.contains("torrent-data"))
    }

    @Test("Uploads a torrent through the older API when it is the only one")
    func legacyTorrentUpload() async throws {
        let body = try await uploadBody(apiInfo: "{}", expectedPath: "/webapi/DownloadStation/task.cgi")

        #expect(body.contains("SYNO.DownloadStation.Task\r\n"))
        #expect(body.contains("name=\"destination\"\r\n\r\nmedia/My \"Été\" Movies\r\n"))
        #expect(body.contains(#"name="file"; filename="a.torrent""#))
    }

    private func uploadBody(apiInfo: String, expectedPath: String) async throws -> String {
        let uploaded = OSAllocatedUnfairLock(initialState: "")
        MockURLProtocol.handler = { request in
            let url = request.url!
            let body = readBody(from: request)
            if url.path.hasSuffix("query.cgi") {
                return okResponse(url: url, json: #"{"success":true,"data":\#(apiInfo)}"#)
            }
            if body.contains("method=login") {
                return okResponse(url: url, json: #"{"success":true,"data":{"sid":"sid+ok"}}"#)
            }
            #expect(url.path == expectedPath)
            #expect(url.query == "_sid=sid%2Bok")
            uploaded.withLock { $0 = body }
            return okResponse(url: url, json: #"{"success":true,"data":{"list_id":[],"task_id":["dbid_1"]}}"#)
        }
        try await makeClient().createTask(
            fileData: Data("torrent-data".utf8),
            filename: "a.torrent",
            destination: "media/My \"Été\" Movies"
        )
        return uploaded.withLock { $0 }
    }

    @Test("Lists shared folders and subfolders")
    func folders() async throws {
        MockURLProtocol.handler = { request in
            let url = request.url!
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let parameters = Dictionary(query.map { ($0.name, $0.value ?? "") }) { first, _ in first }
            switch parameters["method"] {
            case "list_share":
                #expect(parameters["onlywritable"] == "true")
                return okResponse(url: url, json: #"{"success":true,"data":{"total":1,"offset":0,"shares":[{"isdir":true,"name":"media","path":"/media"}]}}"#)
            case "list" where parameters["folder_path"] == #""/media""#:
                #expect(parameters["filetype"] == #""dir""#)
                return okResponse(url: url, json: #"{"success":true,"data":{"total":1,"offset":0,"files":[{"isdir":true,"name":"Movies","path":"/media/Movies"}]}}"#)
            case "list":
                return okResponse(url: url, json: #"{"success":false,"error":{"code":408}}"#)
            default:
                return okResponse(url: url, json: #"{"success":true,"data":{"sid":"sid_ok"}}"#)
            }
        }
        let client = makeClient()

        let shares = try await client.listFolders(in: nil)
        #expect(shares == [RemoteFolder(name: "media", path: "/media")])
        let subfolders = try await client.listFolders(in: shares[0])
        #expect(subfolders.map(\.downloadDestination) == ["media/Movies"])
        await #expect(throws: SynologyError.folderError(code: 408)) {
            try await client.listFolders(in: RemoteFolder(name: "old", path: "/old"))
        }
    }

    @Test("Sends a plus sign as data instead of a space")
    func plusSign() async throws {
        let sent = OSAllocatedUnfairLock<[String]>(initialState: [])
        MockURLProtocol.handler = { request in
            let url = request.url!
            sent.withLock { $0.append(url.query ?? readBody(from: request)) }
            return okResponse(url: url, json: #"{"success":true,"data":{"sid":"sid_ok","files":[]}}"#)
        }
        let client = makeClient(password: "a+b")

        _ = try? await client.listFolders(in: RemoteFolder(name: "C++", path: "/media/C++"))

        let requests = sent.withLock { $0 }
        #expect(requests.contains { $0.contains("passwd=a%2Bb") })
        #expect(requests.contains { $0.contains("/media/C%2B%2B") })
    }

    @Test("Retries API discovery before an upload")
    func discoveryIsRetried() async throws {
        let discoveries = OSAllocatedUnfairLock(initialState: 0)
        let uploadPath = OSAllocatedUnfairLock(initialState: "")
        MockURLProtocol.handler = { request in
            let url = request.url!
            if url.path.hasSuffix("query.cgi") {
                let count = discoveries.withLock { $0 += 1; return $0 }
                if count == 1 { throw URLError(.timedOut) }
                return okResponse(url: url, json: #"{"success":true,"data":{"SYNO.DownloadStation2.Task":{"path":"entry.cgi","minVersion":1,"maxVersion":2}}}"#)
            }
            if !readBody(from: request).contains("method=login") { uploadPath.withLock { $0 = url.path } }
            return okResponse(url: url, json: #"{"success":true,"data":{"sid":"sid_ok"}}"#)
        }

        try await makeClient().createTask(fileData: Data(), filename: "a.torrent", destination: nil)

        #expect(uploadPath.withLock { $0 } == "/webapi/entry.cgi")
    }

    private func makeClient(password: String = "secret") -> SynologyClient {
        let profile = ServerProfile(name: "Home NAS", baseURLString: "https://nas.local:5001", username: "admin")
        let store = SyncInMemoryCredentialStore(initial: [profile.id: password])
        return SynologyClient(profile: profile, credentialStore: store, session: makeSession())
    }

    @Test("Throws missingCredentials when Keychain has no password")
    func missingCredentials() async {
        let profile = ServerProfile(
            name: "Home NAS",
            baseURLString: "https://nas.local:5001",
            username: "admin"
        )
        let store = SyncInMemoryCredentialStore()
        let client = SynologyClient(profile: profile, credentialStore: store, session: makeSession())

        await #expect(throws: SynologyError.missingCredentials) {
            try await client.authenticate()
        }
    }
}
