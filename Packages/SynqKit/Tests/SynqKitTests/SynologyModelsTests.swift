import Foundation
import Testing
@testable import SynqKit

@Suite("Synology Models & Formatters")
struct SynologyModelsTests {
    @Test("Decodes task list with lossy numeric strings and full additional data")
    func decodeTaskList() throws {
        let json = """
        {
          "success": true,
          "data": {
            "total": 2,
            "offset": 0,
            "tasks": [
              {
                "id": "dbid_42",
                "type": "bt",
                "username": "alice",
                "title": "ubuntu-26.04-desktop-amd64.iso",
                "size": "4294967296",
                "status": "downloading",
                "additional": {
                  "detail": {
                    "destination": "downloads",
                    "uri": "magnet:?xt=urn:btih:1234",
                    "connected_seeders": 18,
                    "connected_leechers": 5
                  },
                  "transfer": {
                    "size_downloaded": 2147483648,
                    "size_uploaded": "1073741824",
                    "speed_download": 10485760,
                    "speed_upload": 524288
                  },
                  "file": [
                    {
                      "filename": "ubuntu-26.04-desktop-amd64.iso",
                      "size": 4294967296,
                      "size_downloaded": 2147483648,
                      "wanted": true
                    }
                  ],
                  "tracker": [
                    {
                      "url": "udp://tracker.example.org:6969",
                      "status": "Success",
                      "seeds": 100,
                      "peers": 25
                    }
                  ],
                  "peer": [
                    {
                      "address": "198.51.100.12",
                      "agent": "qBittorrent/5.0",
                      "progress": 0.85,
                      "speed_download": 2097152,
                      "speed_upload": 0
                    }
                  ]
                }
              },
              {
                "id": "dbid_43",
                "type": "https",
                "username": "alice",
                "title": "archive.tar.gz",
                "size": 1000,
                "status": "finished"
              }
            ]
          }
        }
        """

        let response = try JSONDecoder().decode(SynologyResponse<TaskListData>.self, from: Data(json.utf8))
        #expect(response.success == true)
        let tasks = try #require(response.data?.tasks)
        #expect(tasks.count == 2)

        let first = tasks[0]
        #expect(first.id == "dbid_42")
        #expect(first.type == .bt)
        #expect(first.size == 4_294_967_296)
        #expect(first.status == .downloading)
        #expect(first.progress == 0.5)
        #expect(first.downloadSpeed == 10_485_760)
        #expect(first.etaSeconds != nil)
        #expect(first.additional?.file?.count == 1)
        #expect(first.additional?.tracker?.count == 1)
        #expect(first.additional?.peer?.count == 1)

        let second = tasks[1]
        #expect(second.status == .finished)
        #expect(second.progress == 1.0)
        #expect(second.etaSeconds == nil)
    }

    @Test("Describes task error codes", arguments: [
        ("broken_link", "Broken link"),
        ("extract_failed_wrong_password", "Extraction failed: wrong password"),
        ("some_future_code", "some future code"),
        ("", nil),
        (nil, nil)
    ] as [(String?, String?)])
    func taskErrorMessage(code: String?, expected: String?) {
        #expect(TaskStatusExtra(errorDetail: code).errorMessage == expected)
    }

    @Test("Decodes a failed task's error detail")
    func decodeTaskError() throws {
        let json = #"{"id":"dbid_1","title":"t","status":"error","status_extra":{"error_detail":"disk_full"}}"#
        let task = try JSONDecoder().decode(DownloadTask.self, from: Data(json.utf8))
        #expect(task.statusExtra?.errorMessage == "Disk is full")
    }

    @Test("Normalizes server URLs")
    func serverURLNormalization() {
        let withScheme = ServerProfile(name: "NAS", baseURLString: "https://nas.local:5001/", username: "u")
        #expect(withScheme.normalizedBaseURL?.absoluteString == "https://nas.local:5001")

        let withoutScheme = ServerProfile(name: "NAS", baseURLString: "192.168.1.50:5001", username: "u")
        #expect(withoutScheme.normalizedBaseURL?.absoluteString == "https://192.168.1.50:5001")

        let invalid = ServerProfile(name: "NAS", baseURLString: "   ", username: "u")
        #expect(invalid.normalizedBaseURL == nil)
    }

    @Test("Formats bytes, speed, ETA, and ratio")
    func formatters() {
        #expect(SynqFormatters.speed(0) == "0 B/s")
        #expect(SynqFormatters.speed(1_048_576).contains("/s"))
        #expect(SynqFormatters.eta(nil) == "—")
        #expect(SynqFormatters.eta(125).contains("2m"))
        #expect(SynqFormatters.ratio(1.5) == "1.50")
    }
}
