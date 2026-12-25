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
