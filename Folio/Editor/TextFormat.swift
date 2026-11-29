import CryptoKit
import Foundation

/// How a file's bytes were laid out when it was read: the encoding, whether it starts with a BOM, and which line
/// break it uses. The editor's buffer always uses "\n"; saving writes the text back the way it came
/// (docs/editing-spec.md §2.2).
nonisolated struct TextFormat: Equatable, Sendable {
    enum LineEnding: String, Sendable {
        case lf = "\n", crlf = "\r\n", cr = "\r"
    }

    var encoding: String.Encoding
    var bom: Bool
    var lineEnding: LineEnding

    static let plain = TextFormat(encoding: .utf8, bom: false, lineEnding: .lf)

    init(encoding: String.Encoding, bom: Bool, lineEnding: LineEnding) {
        self.encoding = encoding
        self.bom = bom
        self.lineEnding = lineEnding
    }

    /// The format of text as TextLoader read it.
    init(_ loaded: LoadedText) {
        self.init(encoding: loaded.encoding, bom: Self.startsWithBOM(loaded.data, encoding: loaded.encoding),
                  lineEnding: Self.lineEnding(of: loaded.text))
    }

    /// The line break used most; a file that mixes them is written back with that one throughout.
    static func lineEnding(of text: String) -> LineEnding {
        var lf = 0, crlf = 0, cr = 0
        var previousCR = false
        for unit in text.utf16 {
            if unit == 0x0A {
                if previousCR { crlf += 1; cr -= 1 } else { lf += 1 }
                previousCR = false
            } else if unit == 0x0D {
                cr += 1
                previousCR = true
            } else {
                previousCR = false
            }
        }
        if crlf > lf && crlf >= cr { return .crlf }
        if cr > lf && cr > crlf { return .cr }
        return .lf
    }

    /// The buffer's form: every line break as "\n".
    static func normalize(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The bytes to write for buffer text; nil when the encoding can't hold a character in it.
    func encode(_ buffer: String) -> Data? {
        // A "\r" that got into the buffer anyway would be written as "\r\r\n".
        let buffer = Self.normalize(buffer)
        let text = lineEnding == .lf ? buffer : buffer.replacingOccurrences(of: "\n", with: lineEnding.rawValue)
        guard let body = text.data(using: encoding, allowLossyConversion: false) else { return nil }
        return bom ? Self.bomBytes(for: encoding) + body : body
    }

    /// The name shown when a character can't be saved in the file's encoding.
    var encodingName: String { String.localizedName(of: encoding) }

    static func bomBytes(for encoding: String.Encoding) -> Data {
        switch encoding {
        case .utf8: Data([0xEF, 0xBB, 0xBF])
        case .utf16LittleEndian: Data([0xFF, 0xFE])
        case .utf16BigEndian: Data([0xFE, 0xFF])
        case .utf32LittleEndian: Data([0xFF, 0xFE, 0x00, 0x00])
        case .utf32BigEndian: Data([0x00, 0x00, 0xFE, 0xFF])
        default: Data()
        }
    }

    private static func startsWithBOM(_ data: Data, encoding: String.Encoding) -> Bool {
        let bom = bomBytes(for: encoding)
        return !bom.isEmpty && data.starts(with: bom)
    }
}

/// The hash Folio compares texts by: of the buffer form, so a file that only differs in line breaks hashes the same.
nonisolated func textHash(_ text: String) -> String {
    SHA256.hash(data: Data(TextFormat.normalize(text).utf8)).map { String(format: "%02x", $0) }.joined()
}
