import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The ZIP file the router's answers are shared in (01 › *Reporting a problem*), read by macOS's own tools.
@Suite("ZIP file")
struct ZipFileTests {
    @Test("CRC-32, as ZIP files have it")
    func crc() {
        #expect(ZipFile.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(ZipFile.crc32(Data()) == 0)
    }

    #if os(macOS)
        @Test("The demo's answers, compressed: unzip gives them back, dated 1 January 2000")
        func demoAnswers() throws {
            let json = try DemoRouter.bundledFixture().forReport().json.jsonData(pretty: true)
            let zip = ZipFile.data(name: "netzli-IB4-00-15.21.36.json", contents: json)
            #expect(zip.count < json.count / 5, "\(zip.count) of \(json.count) bytes")

            let folder = URL.temporaryDirectory.appending(path: "zip-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appending(path: "netzli-IB4-00-15.21.36.zip")
            try zip.write(to: file)

            let check = String(decoding: try run("/usr/bin/unzip", "-tq", file.path()), as: UTF8.self)
            #expect(check.contains("No errors detected"), "\(check)")
            #expect(try run("/usr/bin/unzip", "-p", file.path(), "netzli-IB4-00-15.21.36.json") == json)
            let listing = String(decoding: try run("/usr/bin/zipinfo", "-T", file.path()), as: UTF8.self)
            #expect(listing.contains("defN"), "compressed")
            #expect(listing.contains("20000101.000000 netzli-IB4-00-15.21.36.json"), "\(listing)")
            #expect(listing.contains("1 file"))
        }

        @Test("A file that doesn't get smaller is stored as it is")
        func stored() throws {
            let zip = ZipFile.data(name: "a.txt", contents: Data("a".utf8))
            let file = URL.temporaryDirectory.appending(path: "zip-\(UUID().uuidString).zip")
            try zip.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            #expect(try run("/usr/bin/unzip", "-p", file.path(), "a.txt") == Data("a".utf8))
            #expect(String(decoding: try run("/usr/bin/zipinfo", file.path()), as: UTF8.self).contains("stor"))
        }

        /// What a tool prints, when it succeeds.
        private func run(_ tool: String, _ arguments: String...) throws -> Data {
            let process = Process()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "\(tool) \(arguments)")
            return data
        }
    #endif
}
