import Foundation
import os
import Testing

/// Answers Download Station requests for `https://<name>.test`, so tests can run `DownloadStore` against several servers.
/// A server reports its own name as its only task, its station version and its default destination.
/// Only the password "good" is accepted.
final class FakeNAS: URLProtocol, @unchecked Sendable {
    struct Server: Sendable {
        var isManager = true
        var failingConfigReads = 0
        var configReads = 0
        var maxDownload = 0
        var maxUpload = 0
        /// Requests with this method get no response until `releaseHeldRequests()`.
        var heldMethod: String?
    }

    static let servers = OSAllocatedUnfairLock<[String: Server]>(initialState: [:])
    private static let heldRequests = OSAllocatedUnfairLock<[(request: FakeNAS, json: String)]>(initialState: [])

    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeNAS.self]
        return configuration
    }

    static func reset() {
        servers.withLock { $0 = [:] }
        heldRequests.withLock { $0 = [] }
    }

    static func configure(_ name: String, _ change: @Sendable (inout Server) -> Void) {
        servers.withLock { change(&$0[name, default: Server()]) }
    }

    /// A download speed that differs between servers with names of different lengths.
    static func speed(of name: String) -> Int64 { Int64(name.count) }

    static func waitForHeldRequest() async throws {
        for _ in 0..<500 where heldRequests.withLock(\.isEmpty) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let isWaiting = heldRequests.withLock { !$0.isEmpty }
        try #require(isWaiting)
    }

    static func releaseHeldRequests() {
        let released = heldRequests.withLock { held in
            defer { held = [] }
            return held
        }
        for (request, json) in released { request.respond(with: json) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host()?.hasSuffix(".test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func stopLoading() {
        Self.heldRequests.withLock { $0.removeAll { $0.request === self } }
    }

    override func startLoading() {
        guard let host = request.url?.host() else { return }
        let name = String(host.dropLast(".test".count))
        let parameters = Self.parameters(of: request)
        let json = Self.response(to: parameters, from: name)

        if let method = parameters["method"], Self.servers.withLock({ $0[name]?.heldMethod }) == method {
            Self.heldRequests.withLock { $0.append((self, json)) }
        } else {
            respond(with: json)
        }
    }

    private func respond(with json: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func response(to parameters: [String: String], from name: String) -> String {
        switch (parameters["api"], parameters["method"]) {
        case (_, "login"):
            return parameters["passwd"] == "good" ? success(#"{"sid":"sid"}"#) : failure(400)
        case (_, "list"):
            return success(#"{"total":1,"offset":0,"tasks":[{"id":"\#(name)","title":"\#(name)"}]}"#)
        case (_, "pause"):
            return failure(500)
        case (_, "delete"):
            return success("[]")
        case (_, "getconfig"):
            let error: Int? = servers.withLock { servers in
                servers[name, default: Server()].configReads += 1
                if servers[name]?.isManager == false { return 105 }
                guard let failures = servers[name]?.failingConfigReads, failures > 0 else { return nil }
                servers[name]?.failingConfigReads -= 1
                return 100
            }
            if let error { return failure(error) }
            let server = servers.withLock { $0[name] ?? Server() }
            return success(#"{"default_destination":"\#(name)","bt_max_download":\#(server.maxDownload),"bt_max_upload":\#(server.maxUpload)}"#)
        case (_, "setserverconfig"):
            configure(name) {
                $0.maxDownload = parameters["bt_max_download"].flatMap(Int.init) ?? $0.maxDownload
                $0.maxUpload = parameters["bt_max_upload"].flatMap(Int.init) ?? $0.maxUpload
            }
            return success("{}")
        case ("SYNO.DownloadStation.Statistic", _):
            return success(#"{"speed_download":\#(speed(of: name)),"speed_upload":0}"#)
        case ("SYNO.DownloadStation.Info", "getinfo"):
            let isManager = servers.withLock { $0[name]?.isManager ?? true }
            return success(#"{"version_string":"\#(name)","is_manager":\#(isManager)}"#)
        default:
            return success("{}")
        }
    }

    private static func success(_ data: String) -> String { #"{"success":true,"data":\#(data)}"# }

    private static func failure(_ code: Int) -> String { #"{"success":false,"error":{"code":\#(code)}}"# }

    private static func parameters(of request: URLRequest) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = request.url?.query(percentEncoded: true) ?? body(of: request)
        let pairs = (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        return Dictionary(pairs) { first, _ in first }
    }

    private static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }
}
