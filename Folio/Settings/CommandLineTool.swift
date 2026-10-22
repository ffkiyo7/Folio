import AppKit
import Observation

/// Installs the bundled `folio` script as /usr/local/bin/folio (a symlink, so it follows app updates).
@Observable
final class CommandLineTool {
    static let shared = CommandLineTool()

    static let defaultLink = URL(fileURLWithPath: "/usr/local/bin/folio")
    static var script: URL? { Bundle.main.url(forResource: "folio", withExtension: nil) }

    private(set) var isInstalled = false
    private(set) var lastError: String?

    init() { refresh() }

    func refresh(link: URL = defaultLink) {
        isInstalled = Self.points(link, to: Self.script)
    }

    static func points(_ link: URL, to script: URL?) -> Bool {
        guard let script, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return false }
        return URL(fileURLWithPath: target).standardizedFileURL == script.standardizedFileURL
    }

    /// Links `link` to the script, replacing what is there. /usr/local/bin usually needs an administrator:
    /// then macOS asks for the password.
    @discardableResult
    func install(link: URL = defaultLink) -> Bool {
        guard let script = Self.script else { lastError = "应用里缺少 folio 脚本。"; return false }
        lastError = nil
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil || fm.fileExists(atPath: link.path) {
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: script)
        } catch {
            let command = "mkdir -p \(Self.quoted(link.deletingLastPathComponent().path)) && ln -sf \(Self.quoted(script.path)) \(Self.quoted(link.path))"
            let source = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
            var info: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&info)
            if let info, (info[NSAppleScript.errorNumber] as? Int) != -128 {
                lastError = info[NSAppleScript.errorMessage] as? String ?? error.localizedDescription
            }
        }
        refresh(link: link)
        return isInstalled
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
