import Foundation

/// The date line above a Markdown document ("更新于 2026年10月22日", Annotate board): the front matter's
/// `updated`, else `lastmod`, else `date`, else the file's modification date.
nonisolated enum DocumentDate {
    static let keys = ["updated", "lastmod", "date"]

    static func line(text: String, modified: Date?, calendar: Calendar = .current) -> String? {
        let parts: (year: Int, month: Int, day: Int)
        if let date = frontMatterDate(text) {
            parts = date
        } else if let modified {
            let c = calendar.dateComponents([.year, .month, .day], from: modified)
            guard let year = c.year, let month = c.month, let day = c.day else { return nil }
            parts = (year, month, day)
        } else {
            return nil
        }
        return "更新于 \(parts.year)年\(parts.month)月\(parts.day)日"
    }

    /// The first of `keys` in a leading YAML front matter block whose value starts with a date
    /// (2026-10-22, 2026/10/22, 2026-10-22T09:30:00Z…).
    static func frontMatterDate(_ text: String) -> (year: Int, month: Int, day: Int)? {
        // Character-wise, so "\r\n" (one Character) ends a line too.
        var lines = text.split(maxSplits: 200, omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }.makeIterator()
        guard let first = lines.next(), first.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var values: [String: Substring] = [:]
        while let line = lines.next() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." { break }
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if keys.contains(key), values[key] == nil { values[key] = line[line.index(after: colon)...] }
        }
        for key in keys {
            if let value = values[key], let date = parse(value) { return date }
        }
        return nil
    }

    private static func parse(_ value: Substring) -> (year: Int, month: Int, day: Int)? {
        let value = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard let match = value.firstMatch(of: /^(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return (year, month, day)
    }
}
