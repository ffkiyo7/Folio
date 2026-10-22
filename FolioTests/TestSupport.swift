import Foundation
import XCTest

/// A fresh folder per test, removed afterwards.
final class TempFolder {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolioTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ name: String, _ text: String, encoding: String.Encoding = .utf8) -> URL {
        write(name, data: text.data(using: encoding)!)
    }

    @discardableResult
    func write(_ name: String, data: Data) -> URL {
        let file = url.appendingPathComponent(name)
        try! data.write(to: file)
        return file.standardizedFileURL
    }

    /// Like an editor or agent saving atomically: write a temp file, rename it over the original.
    func replaceAtomically(_ name: String, _ text: String) {
        let temp = url.appendingPathComponent(".\(name).tmp")
        try! Data(text.utf8).write(to: temp)
        _ = try! FileManager.default.replaceItemAt(url.appendingPathComponent(name), withItemAt: temp)
    }

    func append(_ name: String, _ text: String) {
        let handle = try! FileHandle(forWritingTo: url.appendingPathComponent(name))
        handle.seekToEndOfFile()
        handle.write(Data(text.utf8))
        try! handle.close()
    }

    func setModified(_ name: String, _ date: Date) {
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.appendingPathComponent(name).path)
    }
}

/// Polls the main run loop until the condition holds.
@MainActor
func waitUntil(_ what: String = "condition", timeout: TimeInterval = 5, _ condition: () async -> Bool,
               file: StaticString = #filePath, line: UInt = #line) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("Timed out waiting for \(what)", file: file, line: line)
}
