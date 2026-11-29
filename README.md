# Folio

A native macOS reader for anything Notepad would open: double-click a `.md`, `.txt`, `.log`, `.json` or other text file and it opens instantly. Reading first, with light editing for Markdown and plain text (`docs/editing-spec.md`).

## Scope

- Native SwiftUI app, cold start under half a second; can be set as the default app per file family (Markdown / plain text and logs / code and config)
- Markdown: GitHub-flavored rendering (markdown-it), code highlighting, math
- Code and config: syntax highlighting with line numbers, no soft wrap
- Logs: open at the end and follow new lines; scrolling up pauses following
- Plain text: soft-wrapped body font; encoding detection including GBK / GB18030
- Binary files: say so, with an "open as text anyway" escape hatch
- Live reload when the file changes on disk, keeping the scroll position (works alongside Claude / Codex writing the file)
- In-document search: pick a result to jump to it, with an accent sweep highlight and a wavy underline on the keyword
- File path: click the title for copy path / file name / folder path, reveal in the file manager (QSpace Pro or Finder), and the folder hierarchy; ⌥⌘C copies the absolute path
- Sidebar: outline, plus every file in the same folder sorted by modification time, with a filter field; the two share the height via a draggable divider
- Context menus for selected text, blank area, links and sidebar files
- Split view: up to four files side by side in one window (the sidebar stays on the left); drag a file from the sidebar or Finder to an edge of a pane, or use "在分屏中打开"
- Every menu command and the reading keys can be rebound in Settings › 快捷键
- Light editing (⌘U or the pencil): Markdown and plain text swap to a monospaced source view in place, with syntax colors, line numbers, list continuation, ⌘B / ⌘I / ⌘K, ⌘-click on paths and links, and files dropped in as relative links. ⌘S writes back the file's own encoding, BOM and line breaks, through symlinks; unsaved buffers are kept as drafts and offered back after a crash
- Editing alongside agents: a change on disk is taken over when nothing is unsaved, merged when it touches other lines (one undo step, lines tinted for two seconds), and shown as a conflict otherwise; saving never writes over a version it hasn't seen. Change marks beside the line numbers compare with git HEAD
- Editing extras: `](` completes repository paths (`#` their heading anchors, ``` code languages), resting on a link previews the file, tables move by Tab and line up when the caret leaves, formatted text pastes as Markdown, a click on a change bar puts back just that change, headings / code blocks / comment blocks / front matter fold, and 专注模式 / 打字机滚动 in the View menu
- Review mode (⌥⌘R, app-wide toggle) and agent-readable comments: turn off for a completely clean reading view, or turn on for multi-line rounded highlights (including cross-block head-tail quotes, images and code blocks), right-margin participant avatar clusters (system user avatar + Claude/Codex/Gemini/Cursor icons), a non-focus-stealing "评论" selection bubble, and native in-page `NSPopover` discussion cards. Copy open comments to any agent in one click (zh-Hans / English, canonical absolute paths, auto-detects `AGENTS.md` / `CLAUDE.md`, records a protected baseline snapshot), watch live `Working...` indicators via `folio comments start/stop` sidecar state without touching Markdown, compare baseline vs current in Timeline, and batch-confirm (`全部确认`) into the archive
- Code and logs stay read-only; ⌘E opens any file in an external editor
- Not planned: Quick Look extension

### Opening

- Drop files or folders on a window or on the Dock icon to open them
- Drag a file out of the sidebar into another app: text fields get its absolute path, file targets get the file
- Command line: `folio .` opens the current folder, `folio <file>` opens a file (installed from Settings); `folio comments list|start|stop|reply|resolve` lists, signals working status, and answers comments across a repository without opening a window (the app's executable in `--cli` mode)
- 打开路径… (⇧⌘O, or `/` / `~` in ⌘P): any path, relative ones from the window's folder, Tab-completed, hidden folders included; 打开最近使用的文件 labels files in git worktrees with the worktree's name. Opening a file in a worktree inside the window's repository makes ⌘P and ⇧⌘F search that worktree; open panels remember 显示隐藏文件; an open dotfile is listed in the sidebar
- Global shortcut (default ⌥Space) brings up a panel of recently opened folders from any app
- Session restore: relaunching returns to the last windows, files, scroll positions and split panes; Settings › 通用 › 启动 can show the welcome window instead

### Finding and navigating

- ⌘P fuzzy jump across file names and headings in the window's folder and its subfolders; `file#heading` narrows to one file's headings
- ⇧⌘F full-text search across the folder and its subfolders, results grouped by file; picking one opens the file and highlights the hit
- Both search the folder the window was opened on: in a git repository the files git lists (so `.gitignore` applies), elsewhere everything except hidden, dependency and build folders, up to 5,000 files. The sidebar stays flat: it lists the open file's own folder
- Keyboard: `j`/`k` scroll, `[`/`]` jump between headings, `gg`/`G` go to top/bottom (all rebindable)
- In ⌘P, ⌥↩ opens the pick in a new pane; the same panel picks the file for "在分屏中打开…" (⌥⌘P) and "与…对比…"

### Reading

- File timeline (⌥⌘T, or the clock button in the header): earlier versions of the file, from git when the file is tracked (renames followed, uncommitted changes shown as the newest entry), otherwise from Folio's local snapshots; each version is shown as a diff against the current file, merged or side by side
- Compare: two files in two panes with their lines aligned, differences marked (⇧⌘D switches the marking), scrolling together; from a sidebar file's "与当前文件对比" or "与…对比…"
- Private annotations: select text for a bar with four highlight colors, 添加笔记 and 拷贝 (also "高亮" and "添加笔记…" in the selection's context menu). The notes card in the right column (⌥⌘A) lists them in document order. Each one is kept by its passage and the text around it, so it follows the passage when an agent rewrites the file; when the passage is gone it is listed under "N 条批注找不到原文" to copy or delete. Stored in Folio's own data folder, never written back to the file
- YAML frontmatter is hidden except for one quiet "更新于 …" line above the document; the full block is visible in source view (⌘U)

### Performance

- 10 MB logs and JSON files with thousands of lines open in about a second, using virtualized rendering; logs keep appending live (tail -f). Measured on an Apple Silicon Mac: a 10 MB log (104,000 lines) shows its end in about 0.1 s and each append in about 0.1 s; 10 MB of pretty-printed JSON opens in about 0.15 s. A 4 MB Markdown file with 40,000 headings takes 2–4 s, since Markdown is rendered whole

### Export

- ⌘C on a selection copies rich text (with a plain-text fallback), so pasting into Feishu, Notion or mail keeps the formatting; "拷贝为 Markdown" copies the source; "拷贝全文为富文本" copies the whole document. The copied HTML carries its own styles (light syntax colors, code blocks, tables, quotes); formulas are copied once, as `$TeX$`; task boxes become ☑/☐; the copy buttons and the "更新于" line are left out
- Optional: copy a mouse selection as soon as it is made (Settings › 通用 › 阅读 › 选中文字后自动拷贝, off by default)

## Implementation

### Stack

- macOS 26 or later (Liquid Glass via `.glassEffect()` and native controls), Swift 6, SwiftUI app lifecycle; AppKit where SwiftUI falls short (window tabbing and restoration, drag out with multiple pasteboard types, global hotkey, context menus on web content)
- Xcode project `Folio.xcodeproj`, no third-party Swift packages unless a step really needs one
- Rendering: one `WKWebView` per window renders every file type. Bundled offline in the app: markdown-it (GFM plugins), highlight.js, KaTeX. Swift passes the text in, JS renders it; the outline, search results and scroll position go back over a `WKScriptMessageHandler`. The calls and messages are typed on the Swift side (`PageCall`, `PageMessage` in `Reader/PageProtocol.swift`). A pre-warmed web view keeps cold start under half a second. The page's CSP allows only the app's own scripts, so inline HTML in a document can never run code, even past the sanitizer; images may load from anywhere.
- Large files: code, logs and plain text over 1 MB are shown as line views, which keep only the visible rows in the DOM once a file has more than 5,000 lines; code over 1 MB has no syntax colors. Markdown is always rendered whole. A log that grows is read from its new bytes only, and only the new lines are formatted
- File watching: `DispatchSource` on the file descriptor; on rename or delete (atomic saves by editors and agents) reopen by path, and fall back to the "file moved/deleted" state. Files are read, not memory-mapped, since they are often being written. The folder list uses FSEvents and refreshes only for changes directly in the folder.
- Encoding: BOM, then UTF-8, then GB18030 (`CFStringConvertEncodingToNSStringEncoding`); binary is detected by NUL bytes in the first 8 KB
- Data folder `~/Library/Application Support/Folio/`: annotations and session state in SQLite (system `libsqlite3`), local snapshots as content-addressed files
- Timeline: `/usr/bin/git log --follow` and `git show` when the file is in a repo, otherwise local snapshots
- Global shortcut: Carbon `RegisterEventHotKey`
- CLI: a `folio` shell script inside the app bundle that calls `open -b <bundle id>`; Settings symlinks it into `/usr/local/bin`
- Not sandboxed (folder listing, git, CLI). Release builds are signed with the local Apple Development certificate (team DY725KK25V), so the signature stays the same between builds and Launch Services keeps Folio as the default app; Debug builds stay ad-hoc, so tests never touch the keychain. Not notarized (no Developer ID): `tools/package.sh` builds Release and zips it to `build/release/`; on another Mac the app has to be allowed once in System Settings › Privacy & Security
- Split view: the window's model (`ReaderModel`) holds the sidebar, the header and 1–4 panes (`Pane`), each with its own document, web view, outline and search; the header and sidebar act on the focused pane
- Diff: a Swift line diff (Myers, `History/LineDiff.swift`) feeds both the timeline and compare; the page only draws it
- Local snapshots: taken when Folio sees an open file change (not for git-tracked files, logs or files over 2 MB); changes within a minute are folded into one; each file keeps its newest 50 or 30 days, 500 MB in all

### Layout

```
Folio/
  App/          FolioApp, window and session restore, menus and shortcuts
  Document/     the open file (DocumentState): loading, encoding detection, file type, watcher
  Folder/       folder listing (FSEvents), sort by mtime, filter; the recursive index for ⌘P and ⇧⌘F
  Reader/       the window's model and its panes, split layout, WKWebView host, Swift <-> JS bridge and its protocol
  Sidebar/      outline, files list, divider
  Search/       in-document search, ⌘P, folder search
  History/      git timeline, local snapshots, diff
  Annotations/  highlights and notes: model, store, notes card
  Settings/     settings tabs, the shortcut store and its recorder
  Web/          the page: index.html and style.css, plus renderer.js, errors.js and vendor/ built by tools/web
tools/web/      src/ holds the renderer's modules (render, markdown, lines, search, outline, diff, annotations, copy, …); build.mjs bundles them and the npm dependencies; test/ has node tests for the pure ones
tools/package.sh   Release build, zipped
```

### Milestones

1. Reading window: open a file by double-click, drag-drop and `open`; Markdown, code, log and plain-text rendering; live reload keeping scroll; title path menu; file states (moved/deleted, empty, binary). Boards: Main, Dark, FileTypes, States.
2. Sidebar: outline, same-folder files with filter and divider, collapse, context menus, drag out. Boards: Main, Menus, DragDrop.
3. Finding: in-document search, ⌘P, folder search. Boards: Main, QuickOpen, FolderSearch.
4. Opening: welcome window, settings, default-app setup, session restore, global shortcut panel, CLI. Boards: Welcome, Settings, Launcher.
5. Reading extras: timeline, compare, annotations, frontmatter date line. Boards: Timeline, Compare, Annotate.
6. Performance pass on 10 MB files, rich-text copy, signing and release.

Milestones 1–6 are done, plus split view, rebindable shortcuts, auto-copy and the startup choice (see `docs/feature-plan.md`). The editing spec's M1–M6 are in (progress in `docs/editing-spec.md` §7). Not done: checking every board against the running app in light and dark, and the hands-on checks the spec marks 🧑.

Each milestone ends with the app runnable and checked against its boards in both light and dark.

### Design tokens

| Token | Light | Dark |
|---|---|---|
| Accent (default, user-selectable: blue, purple, orange, green) | `#34C759` | `#34C759` |
| Text | `#1D1D1F` | `#F5F5F7` |
| Secondary text | `#6E6E73` | `#A1A1A6` |
| Window corner radius | 26 | 26 |
| Sidebar panel radius | 16 | 16 |
| Body text | 15 pt, line height 1.85 | same |
| Sidebar folder header / file rows / outline | 13 pt semibold / 12 pt / 13 pt | same |
| Code font | SF Mono 13 pt | same |
| UI font | SF Pro + PingFang SC | same |

Glass backgrounds, shadows and highlight colors are in each board's `renderVals()`. Those are prototype stand-ins; use the system materials instead.

## Design

- Canvas: https://claude.ai/artifact/T9x8KxBmAdTv176kCB2iwN (the boards load the canvas runtime, so open them there; the files in `design/` are readable as source)
- Local copy of the artboards in `design/`:
  - `Main.dc.html` / `Dark.dc.html`: reading window (path menu, update notice, same-folder files)
  - `Menus.dc.html`: context menus
  - `FileTypes.dc.html`: code, log and plain-text views
  - `QuickOpen.dc.html`: ⌘P jump to file or heading
  - `FolderSearch.dc.html`: full-text search across the folder
  - `Launcher.dc.html`: recent folders panel from the global shortcut
  - `DragDrop.dc.html`: dropping a folder on the window, dragging a file out into another app
  - `Timeline.dc.html`: file history (git or local snapshots) as a diff
  - `Compare.dc.html`: two files side by side
  - `Annotate.dc.html`: highlights, notes and the frontmatter date line
  - `States.dc.html`: file moved/deleted, empty, not a text file
  - `Welcome.dc.html`: window shown when no file is open
  - `Settings.dc.html`: settings window

## Design decisions

- Menus, toolbar, search field, sidebar, buttons and popovers use the system Liquid Glass material (SwiftUI `.glassEffect()` / native controls). The prototype only fakes it with blur; refraction is expected to come from the real implementation.
- No inline keyboard hints in the product UI (e.g. "↑↓ 选择 · ↩ 跳转 · esc 关闭"). Shortcuts live in menus, as macOS does.
- File-updated notice: the path line under the title swaps to "● 刚刚更新" for a few seconds, no floating toast. Copy confirmations ("✓ 已拷贝路径"), "✓ 已保存" and "● 已合并外部改动" use the same slot, and hovering it shows word, character and reading-time counts. The editor has no toolbar or status bar.
- Search field: the result count sits in a small accent capsule inside the field (grey "0" when nothing matches); close is a separate glass circle button next to the field. Search fields have no clear "×" inside them (Esc clears); in the document search it would duplicate the close button.
- Sidebar folder section is headed by a folder icon and the folder name; clicking it copies the folder's absolute path and briefly shows "✓ 已拷贝文件夹路径".
- Below it, the sidebar lists every openable file in the folder, newest change first, with relative times. There is no fixed "recent N": how many rows show depends only on the height the section gets, and the rest scroll. Dotfiles are hidden. Each row shows the file's type icon from the system (`NSWorkspace.shared.icon(for: UTType)`), the same one QSpace Pro and Finder show; the prototype stands in with colored per-type page icons.
- A short filter field is always visible at the bottom of the files section (like Xcode's navigator filter). Type-to-select in the list also works, but it is invisible, so it is a bonus, not the way to find a file.
- Outline and files split the sidebar with a draggable divider. Files default to about a third of the height, at least three rows; the height is remembered.
- The outline has no "大纲" header: the headings speak for themselves. A document with a single H1 treats it as the title (the window already shows the file name), so the outline starts at H2; this also avoids a top entry that reads like the folder or app name. The current heading (the first one visible in the reading area) is shown in accent-colored bold text, with no fill (the fill is reserved for the open file in the files list). To give the outline's space to the files, drag the divider up; files without an outline (plain text, logs, code) get the whole sidebar.
- The files section collapses, giving the outline the whole sidebar. Its disclosure chevron sits at the right end of the folder header and appears on hover; it stays faintly visible while collapsed. Clicking the folder name does not collapse it, because that copies the path. Collapse state is remembered across files.
- No Quick Look extension: the owner browses files in QSpace Pro and rarely uses Quick Look, and Folio itself opens fast enough.
- Dropping a folder on a window opens it in a new window, so the current one is not lost. The drop target is an accent outline over the whole window with "松开以打开「…」".
- A file dragged out of the sidebar puts both the file URL and its absolute path on the drag pasteboard, so each app takes whichever it understands.
- ⌘P results are grouped as files, then headings; matched characters are bold in the accent color. With `#` in the query, a "标题" tag appears in the field and only headings are listed.
- Folder search replaces the sidebar with a search field and grouped results (line number plus snippet); the reading area shows the picked file with the hit marked the same way as in-document search.
- The global shortcut panel lists folders with the file last read in each; choosing one reopens that file. "打开其他文件夹…" sits at the bottom.
- The right column (⌥⌘I, the header's sidebar.right button) follows Claude's desktop app rather than the boards: search, notes and the timeline are cards stacked in one full-height column on the sidebar material, each folded by its title row and reordered by its grip; the column scrolls on its own, and the page's scroll bar sits at the window's right edge past it. It replaced separate glass panels and header buttons for each.
- The timeline lists versions without changing the page; picking one shows its diff, which shows both line numbers, +/− counts in the header, and a 合并/并排 switch. A chip says whether the history comes from Git or local snapshots. Snapshots are taken when Folio sees the file change and live in its own data folder.
- Side-by-side compare aligns the two files; changed lines are tinted yellow, added green, removed red, and the missing side is hatched. "标出差异" turns the tint and padding off to just read two files next to each other.
- Annotations: selecting text shows a small toolbar (four highlight colors, 添加笔记, 拷贝). The notes are a card in the right column; their entries are in document order and numbered like small badges after the highlights. The board puts each note beside its line in the margin; a list was chosen so notes stay readable in narrow split panes.
- Header: the pencil (Markdown and plain text only, accent-tinted while editing), the right column's button, and ⋯. The ⋯ menu holds 在编辑器中打开 (⌘E still works from the menu bar), 共享…, 在分屏中打开…, 与…对比… and 设置…. No permanent gear button: Settings is also in the welcome window and at the end of the blank-area context menu.
- Split panes: each pane has a small title row (file name, × on hover) once there are two; the focused one's is in the accent color. Files already open in another pane get a dot in the sidebar.
- Settings tabs: 通用 (启动时显示, default apps, command line, reading, file updates), 外观, 快捷键 (every command, grouped, with ↺ per row and 全部恢复默认).
- Comments live in the file as HTML comments (`docs/editing-spec.md` §4.2, option A), so any agent reading the file sees them; Folio's own data folder only keeps what was archived and what has been read. One parser and writer (`KaniFormat`) serves the app and `folio comments`. The page gets the parsed threads (`setComments`) and only places anchors, underlines and bubbles; the kani blocks render as hidden anchors, and one left unclosed shows as raw text instead of swallowing the rest of the file. The discussions are in the right column's 评论 card rather than margin cards beside the text, for the same reason as notes: they stay readable in narrow split panes.
- Spec only, no screen: the CLI itself, session restore, `j`/`k`/`[`/`]`/`gg`/`G`, virtualized rendering for large files, rich-text copy formats.

## Development

- Build and run: open `Folio.xcodeproj` in Xcode, or `xcodebuild -scheme Folio build`
- Tests: `xcodebuild -scheme Folio test`. `FolioTests` is hosted in the app; the rules for what gets an e2e test are in `AGENTS.md`. Besides unit tests for encoding detection, log growth, file kinds, relative times, the file watcher, folder listing, the recursive file index, the SQLite store, the page messages, shortcuts, split layout, the line diff, git log parsing, snapshot retention and the date line, `ReaderEndToEndTests` opens real windows and checks the rendered page (Markdown features, rich-text copy, sanitizing and the CSP, outline jumps, reload keeping scroll, annotations following their text, split view, compare, log tail, a deleted file coming back, links), `TimelineEndToEndTests` runs the timeline on a real git repository, `SearchEndToEndTests` covers ⌘F, ⌘P (⌥↩ included) and folder search, and `AppEndToEndTests` covers the welcome window, settings (auto-copy included), session restore with split panes, the recent-folders panel and the `folio` command (run for real against the test host). `cd tools/web && npm test` runs the node tests for the annotation anchoring
- Release: `tools/package.sh` (may ask once for the keychain password to use the signing key)
- Web code: the renderer's source is `tools/web/src`; `Folio/Web/renderer.js`, `errors.js` and `vendor/` are built from it and committed, so building the app needs no node. After editing `src/`, run `npm run build:renderer` in `tools/web`; after changing a dependency in `tools/web/package.json`, `npm install && npm run build`
