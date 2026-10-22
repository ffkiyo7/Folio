import Foundation

struct LoadedText: Sendable {
    var text: String
    var data: Data
    var encoding: String.Encoding
    /// Shown after the path when the file is not UTF-8.
    var encodingLabel: String?
}

enum LoadResult: Sendable {
    case text(LoadedText)
    case empty
    case binary
    case missing
    case failed(String)
}

/// Reads a file and works out its encoding: BOM, then UTF-8, then GB18030. NUL bytes in the first 8 KB mean binary.
enum TextLoader {
    nonisolated static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    )

    nonisolated static func load(_ url: URL, forceText: Bool) -> LoadResult {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .missing
        } catch {
            if !FileManager.default.fileExists(atPath: url.path) { return .missing }
            return .failed(error.localizedDescription)
        }
        if data.isEmpty { return .empty }
        guard let decoded = decode(data, forceText: forceText) else { return .binary }
        return .text(decoded)
    }

    nonisolated static func decode(_ data: Data, forceText: Bool) -> LoadedText? {
        let bytes = [UInt8](data.prefix(4))
        func has(_ bom: [UInt8]) -> Bool { bytes.starts(with: bom) }

        let boms: [([UInt8], String.Encoding, String)] = [
            ([0xEF, 0xBB, 0xBF], .utf8, ""),
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian, "UTF-32"),
            ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian, "UTF-32"),
            ([0xFF, 0xFE], .utf16LittleEndian, "UTF-16"),
            ([0xFE, 0xFF], .utf16BigEndian, "UTF-16")
        ]
        for (bom, encoding, label) in boms where has(bom) {
            if let text = String(data: data.dropFirst(bom.count), encoding: encoding) {
                return LoadedText(text: text, data: data, encoding: encoding, encodingLabel: label.isEmpty ? nil : label)
            }
        }

        if !forceText && data.prefix(8192).contains(0) { return nil }

        if let text = String(data: data, encoding: .utf8) {
            return LoadedText(text: text, data: data, encoding: .utf8, encodingLabel: nil)
        }
        if let text = String(data: data, encoding: gb18030) {
            return LoadedText(text: text, data: data, encoding: gb18030, encodingLabel: "GB18030")
        }
        if forceText {
            // "Open as text anyway": like Notepad, show whatever the bytes give.
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\0", with: "\u{2400}")
            return LoadedText(text: text, data: data, encoding: .utf8, encodingLabel: nil)
        }
        if let text = String(data: data, encoding: .isoLatin1) {
            return LoadedText(text: text, data: data, encoding: .isoLatin1, encodingLabel: "Latin-1")
        }
        return nil
    }
}
