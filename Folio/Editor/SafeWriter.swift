import Foundation

/// Writes the editor's text to disk without losing anything (docs/editing-spec.md §2.2): to the real path behind
/// a symbolic link, atomically (a temporary file renamed over the old one), with the file's permissions, encoding,
/// BOM and line breaks kept. It refuses to write over a version it hasn't seen.
nonisolated enum SafeWriter {
    enum Outcome: Equatable, Sendable {
        /// Written; the hash of the text now on disk.
        case saved(hash: String)
        /// The file on disk is no longer the version the editor started from (an agent wrote it meanwhile).
        case changedOnDisk(String)
    }

    enum Failure: Error, Equatable, Sendable {
        /// A character the file's encoding can't hold.
        case encoding(String)
        /// The folder the file was in is gone.
        case folderGone
        case write(String)

        var message: String {
            switch self {
            case .encoding(let name): "有些字符无法用 \(name) 编码保存。"
            case .folderGone: "文件所在的文件夹已经不在了。"
            case .write(let message): message
            }
        }
    }

    /// `baseHash` is the hash of the text the editor last read or saved; nil skips the check (a file being
    /// recreated, or "保留我的").
    static func save(_ text: String, format: TextFormat, to url: URL, baseHash: String?) throws(Failure) -> Outcome {
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: target.path)
        if let baseHash, exists, let disk = try? Data(contentsOf: target) {
            let diskText = TextLoader.decode(disk, forceText: true)?.text ?? ""
            if textHash(diskText) != baseHash { return .changedOnDisk(TextFormat.normalize(diskText)) }
        }
        let folder = target.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw .folderGone }
        guard let data = format.encode(text) else { throw .encoding(format.encodingName) }

        let temp = folder.appendingPathComponent(".\(target.lastPathComponent).folio-\(UUID().uuidString.prefix(8))")
        do {
            try data.write(to: temp)
        } catch {
            throw .write(error.localizedDescription)
        }
        if exists, let permissions = try? fm.attributesOfItem(atPath: target.path)[.posixPermissions] {
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: temp.path)
        }
        guard rename(temp.path, target.path) == 0 else {
            let message = String(cString: strerror(errno))
            try? fm.removeItem(at: temp)
            throw .write(message)
        }
        return .saved(hash: textHash(text))
    }
}
