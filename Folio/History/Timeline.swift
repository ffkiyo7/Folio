import Foundation
import Observation

/// The timeline card (⌥⌘T, Timeline board): the focused pane's file and its earlier versions. The history comes
/// from git when the file is tracked, else from Folio's local snapshots. Once a version is picked the pane shows
/// its diff against the file as it is now; picking the current version, or closing the diff, puts the document
/// back where it was.
@Observable
final class Timeline {
    enum Source { case git, snapshots }

    enum Layout: String, CaseIterable, Identifiable {
        case unified, split
        var id: String { rawValue }
        var label: String { self == .unified ? "合并" : "并排" }
    }

    struct Version: Identifiable, Equatable {
        enum Origin: Equatable {
            case commit(GitHistory.Commit)
            case snapshot(String)
            case now
        }

        let id: String
        let title: String
        /// The short commit hash; empty for snapshots.
        let tag: String
        let time: String
        let date: Date
        /// What the others are compared against; it can't be picked.
        let isCurrent: Bool
        let origin: Origin
    }

    struct Baseline: Equatable, Sendable {
        var hash: String
        var taken: Date
    }

    static let layoutKey = "timelineLayout"

    let url: URL
    private(set) var source: Source?
    private(set) var versions: [Version] = []
    private(set) var selectedID: String?
    private(set) var loading = true
    private(set) var added = 0
    private(set) var removed = 0
    var layout: Layout {
        didSet {
            guard layout != oldValue else { return }
            UserDefaults.standard.set(layout.rawValue, forKey: Self.layoutKey)
            show()
        }
    }

    @ObservationIgnored private weak var pane: Pane?
    @ObservationIgnored private var repository: URL?
    @ObservationIgnored private var oldText: String?
    /// Bumped by each pick and each diff, so only the latest one lands.
    @ObservationIgnored private var picks = 0
    @ObservationIgnored private var renders = 0
    @ObservationIgnored private var pendingBaseline: Baseline?
    @ObservationIgnored private var pendingFallbackSelect = false

    init(pane: Pane, url: URL) {
        self.pane = pane
        self.url = url
        layout = UserDefaults.standard.string(forKey: Self.layoutKey).flatMap(Layout.init) ?? .unified
    }

    var selected: Version? { versions.first { $0.id == selectedID } }

    /// A version is picked: the pane shows its diff instead of the document.
    var showingDiff: Bool { selectedID != nil }

    /// "a1f3c2e · 2 小时前 → 当前", "今天 11:05 的快照 → 当前".
    var compareLabel: String {
        guard let selected else { return "" }
        switch selected.origin {
        case .commit(let commit): return "\(commit.short) · \(HistoryTime.relative(commit.date)) → 当前"
        case .snapshot: return "\(HistoryTime.clock(selected.date)) 的快照 → 当前"
        case .now: return ""
        }
    }

    // MARK: Loading

    func start() {
        let url = url
        let current = pane?.document?.text ?? ""
        let snapshots = LocalSnapshots.shared.list(url.standardizedFileURL.path)
        Task {
            let git = await Task.detached(priority: .userInitiated) { () -> (URL, [GitHistory.Commit], Bool)? in
                guard let (repo, commits) = GitHistory.commits(for: url) else { return nil }
                // Uncommitted changes when the file differs from its newest commit.
                let dirty = GitHistory.content(of: commits[0], in: repo).map { $0 != current } ?? true
                return (repo, commits, dirty)
            }.value
            if let (repo, commits, dirty) = git {
                repository = repo
                source = .git
                versions = Self.gitVersions(commits, dirty: dirty, modified: pane?.document?.modified)
                // Versions Folio kept before writing over them (保留我的) are listed among the commits.
                let currentHash = LocalSnapshots.hash(current)
                let kept = Self.snapshotVersions(snapshots, currentHash: currentHash).filter { !$0.isCurrent }
                if !kept.isEmpty {
                    let head = versions.prefix { $0.isCurrent }
                    versions = Array(head) + (versions.dropFirst(head.count) + kept).sorted { $0.date > $1.date }
                }
            } else {
                source = .snapshots
                versions = Self.snapshotVersions(snapshots, currentHash: LocalSnapshots.hash(current))
            }
            loading = false
            applyPendingSelection()
        }
    }

    /// Selects the review baseline snapshot (or falls back to the newest prior snapshot / Git HEAD)
    /// once versions are loaded; reloads if the baseline snapshot was just written.
    func selectBaseline(_ baseline: Baseline?) {
        pendingBaseline = baseline
        pendingFallbackSelect = true
        if !loading {
            if let baseline, version(matching: baseline) == nil {
                loading = true
                start()
            } else {
                applyPendingSelection()
            }
        }
    }

    private func applyPendingSelection() {
        guard pendingFallbackSelect else { return }
        let baseline = pendingBaseline
        pendingBaseline = nil
        pendingFallbackSelect = false
        if let baseline, let target = version(matching: baseline) {
            select(target)
        } else if let fallback = versions.first(where: { !$0.isCurrent }) {
            select(fallback)
        }
    }

    private func version(matching baseline: Baseline) -> Version? {
        let candidates = versions.filter { v in
            guard !v.isCurrent, case .snapshot(let h) = v.origin else { return false }
            return h == baseline.hash
        }
        if let exact = candidates.first(where: { abs($0.date.timeIntervalSince(baseline.taken)) < 2.0 }) {
            return exact
        }
        return candidates.first
    }

    static func gitVersions(_ commits: [GitHistory.Commit], dirty: Bool, modified: Date?, now: Date = .now) -> [Version] {
        var versions: [Version] = []
        if dirty {
            versions.append(Version(id: "now", title: "未提交的修改", tag: "", time: HistoryTime.relative(modified ?? now, now: now),
                                    date: modified ?? now, isCurrent: true, origin: .now))
        }
        for (i, commit) in commits.enumerated() {
            let current = !dirty && i == 0
            versions.append(Version(id: commit.hash, title: commit.subject, tag: commit.short,
                                    time: current ? "当前" : HistoryTime.relative(commit.date, now: now),
                                    date: commit.date, isCurrent: current, origin: .commit(commit)))
        }
        return versions
    }

    static func snapshotVersions(_ records: [LocalSnapshots.Record], currentHash: String, now: Date = .now) -> [Version] {
        var versions: [Version] = []
        if records.first?.hash != currentHash {
            versions.append(Version(id: "now", title: "当前", tag: "", time: "刚刚", date: now, isCurrent: true, origin: .now))
        }
        for (i, r) in records.enumerated() {
            let current = i == 0 && r.hash == currentHash
            var time = HistoryTime.clock(r.taken, now: now)
            let counts = [r.added > 0 ? "+\(r.added)" : nil, r.removed > 0 ? "−\(r.removed)" : nil].compactMap { $0 }
            if !counts.isEmpty && i < records.count - 1 { time += " · " + counts.joined(separator: " ") }
            versions.append(Version(id: "\(r.hash)@\(r.taken.timeIntervalSince1970)", title: current ? "当前" : (r.pinned ? "审阅基线" : "本地快照"),
                                    tag: "", time: time, date: r.taken, isCurrent: current, origin: .snapshot(r.hash)))
        }
        return versions
    }

    // MARK: Picking a version

    /// The current version is the document itself: picking it closes the diff.
    func select(_ version: Version) {
        guard !version.isCurrent else {
            closeDiff()
            return
        }
        selectedID = version.id
        picks += 1
        let pick = picks
        let repo = repository
        Task {
            let text: String? = switch version.origin {
            case .commit(let commit):
                await Task.detached(priority: .userInitiated) { repo.flatMap { GitHistory.content(of: commit, in: $0) } }.value
            case .snapshot(let hash):
                LocalSnapshots.shared.content(hash: hash)
            case .now:
                nil
            }
            guard pick == picks else { return }
            oldText = text ?? ""
            show(toChange: true)
        }
    }

    /// Back to the document, where the reader was.
    func closeDiff() {
        guard selectedID != nil else { return }
        selectedID = nil
        picks += 1
        oldText = nil
        added = 0
        removed = 0
        pane?.showDocument()
    }

    /// The file changed on disk while a diff shows: the diff follows.
    func currentChanged() {
        show()
    }

    private func show(toChange: Bool = false) {
        guard let pane, let oldText else { return }
        let new = pane.document?.text ?? ""
        let layout = layout
        renders += 1
        let render = renders
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (DiffPayload, Int, Int) in
                let a = LineDiff.lines(oldText), b = LineDiff.lines(new)
                let ops = LineDiff.ops(a, b)
                let counts = LineDiff.counts(ops)
                let rows = layout == .unified ? LineDiff.unified(ops) : LineDiff.aligned(ops)
                let payload = DiffPayload(layout: layout == .unified ? .unified : .split, old: a.map(String.init),
                                          new: b.map(String.init), rows: rows, toChange: toChange)
                return (payload, counts.added, counts.removed)
            }.value
            guard render == renders, showingDiff, let pane = self.pane, pane.timeline === self else { return }
            added = result.1
            removed = result.2
            pane.web.send(.renderDiff(result.0))
        }
    }
}
