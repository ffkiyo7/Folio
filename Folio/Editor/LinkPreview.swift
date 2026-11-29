import AppKit
import SwiftUI

/// 悬停预览 (docs/editing-spec.md §1.4): resting the pointer on a relative link shows the start of the file it
/// points at, or of the section its #anchor names, rendered.
enum LinkPreview {
    /// The lines to show: from the anchor's heading when there is one, without front matter or comment blocks.
    static func excerpt(_ text: String, fragment: String?, limit: Int = 14) -> [String] {
        let all = TextFormat.normalize(text).components(separatedBy: "\n")
        var start = 0
        if all.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = all.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) {
            start = end + 1
        }
        if let fragment, !fragment.isEmpty {
            let anchors = LinkCompletion.anchors(text)
            let headings = SourceOutline.headings(text)
            if let i = anchors.firstIndex(of: fragment.lowercased()), i < headings.count { start = headings[i].line }
        }
        var out: [String] = []
        var inComment = false
        for line in all.dropFirst(start) {
            if inComment { if line.contains("-->") { inComment = false }; continue }
            if KaniFormat.isStart(line) { inComment = !line.contains("-->"); continue }
            if out.isEmpty && line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            out.append(line)
            if out.count >= limit { break }
        }
        while out.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { out.removeLast() }
        return out
    }

    private static var popover: NSPopover?

    static func show(_ url: URL, fragment: String?, relativeTo rect: NSRect, of view: NSView) {
        close()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe).prefix(256 * 1024),
              let text = TextLoader.decode(Data(data), forceText: false)?.text else { return }
        let lines = excerpt(text, fragment: fragment)
        guard !lines.isEmpty else { return }
        let p = NSPopover()
        p.behavior = .semitransient
        p.animates = true
        p.contentViewController = NSHostingController(rootView: LinkPreviewView(name: url.lastPathComponent, lines: lines,
                                                                                markdown: FileKind(url: url).isMarkdown))
        popover = p
        p.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    static func close() {
        popover?.close()
        popover = nil
    }
}

private struct LinkPreviewView: View {
    let name: String
    let lines: [String]
    let markdown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
        .padding(12)
        .frame(width: 380, alignment: .leading)
    }

    @ViewBuilder private func row(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !markdown {
            Text(line).font(.system(size: 11, design: .monospaced)).lineLimit(1)
        } else if let level = trimmed.prefix(while: { $0 == "#" }).count as Int?, level > 0, level <= 6, trimmed.dropFirst(level).hasPrefix(" ") {
            inline(String(trimmed.dropFirst(level + 1)))
                .font(.system(size: level == 1 ? 16 : level == 2 ? 14 : 13, weight: .semibold))
                .padding(.top, 2)
        } else if trimmed.isEmpty {
            Spacer().frame(height: 4)
        } else {
            inline(line).font(.system(size: 12)).lineLimit(3)
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: s, options: options)) ?? AttributedString(s))
    }
}
