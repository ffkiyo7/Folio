# Folio

A native macOS reader for anything Notepad would open: double-click a `.md`, `.txt`, `.log`, `.json` or other text file and it opens instantly. Read-only by design.

## Scope

- Native SwiftUI app, cold start under half a second; can be set as the default app per file family (Markdown / plain text and logs / code and config)
- Markdown: GitHub-flavored rendering (markdown-it), code highlighting, math; ⌘U shows the source
- Code and config: syntax highlighting with line numbers, no soft wrap
- Logs: open at the end and follow new lines; scrolling up pauses following
- Plain text: soft-wrapped body font; encoding detection including GBK / GB18030
- Binary files: say so, with an "open as text anyway" escape hatch
- Live reload when the file changes on disk, keeping the scroll position (works alongside Claude / Codex writing the file)
- In-document search: pick a result to jump to it, with an accent sweep highlight and a wavy underline on the keyword
- File path: click the title for copy path / file name / folder path, reveal in the file manager (QSpace Pro or Finder), and the folder hierarchy; ⌥⌘C copies the absolute path
- Sidebar: outline, plus every file in the same folder sorted by modification time, with a filter field; the two share the height via a draggable divider
- Context menus for selected text, blank area, links and sidebar files
- Not an editor: ⌘E opens the file in an external editor
- Not planned: Quick Look extension

### Opening

- Drop files or folders on a window or on the Dock icon to open them
- Drag a file out of the sidebar into another app: text fields get its absolute path, file targets get the file
- Command line: `folio .` opens the current folder, `folio <file>` opens a file (installed from Settings)
- Global shortcut (default ⌥Space) brings up a panel of recently opened folders from any app
- Session restore: relaunching returns to the last folder, file and scroll position

### Finding and navigating

- ⌘P fuzzy jump across file names and headings; `file#heading` narrows to one file's headings
- ⇧⌘F full-text search across the folder, results grouped by file; picking one opens the file and highlights the hit
- Keyboard: `j`/`k` scroll, `[`/`]` jump between headings, `gg`/`G` go to top/bottom

### Reading

- File timeline (⌥⌘T): earlier versions of the file, from git when the file is tracked, otherwise from Folio's local snapshots; each version is shown as a diff against the current file
- Two files side by side, with differences marked (switchable off)
- Private annotations: highlights and notes are stored in Folio's own data folder, never written back to the file
- YAML frontmatter is hidden except for one quiet "更新于 …" line above the document; the full block is visible in source view (⌘U)

### Performance

- 10 MB logs and JSON files with thousands of lines open in about a second, using virtualized rendering; logs keep appending live (tail -f)

### Export

- ⌘C on a selection copies rich text (with a plain-text fallback), so pasting into Feishu, Notion or mail keeps the formatting; "拷贝为 Markdown" copies the source; "拷贝全文为富文本" copies the whole document

## Implementation

### Stack

- macOS 26 or later (Liquid Glass via `.glassEffect()` and native controls), Swift 6, SwiftUI app lifecycle; AppKit where SwiftUI falls short (window tabbing and restoration, drag out with multiple pasteboard types, global hotkey, context menus on web content)
- Xcode project `Folio.xcodeproj`, no third-party Swift packages unless a step really needs one
- Rendering: one `WKWebView` per window renders every file type. Bundled offline in the app: markdown-it (GFM plugins), highlight.js, KaTeX. Swift passes the text in, JS renders it; the outline, search results and scroll position go back over a `WKScriptMessageHandler`. A pre-warmed web view keeps cold start under half a second.
- Large files (over ~1 MB, or logs): the JS side renders a virtualized line list instead of the whole document
- File watching: `DispatchSource` on the file descriptor; on rename or delete (atomic saves by editors and agents) reopen by path, and fall back to the "file moved/deleted" state. The folder list uses FSEvents.
- Encoding: BOM, then UTF-8, then GB18030 (`CFStringConvertEncodingToNSStringEncoding`); binary is detected by NUL bytes in the first 8 KB
- Data folder `~/Library/Application Support/Folio/`: annotations and session state in SQLite (system `libsqlite3`), local snapshots as content-addressed files
- Timeline: `/usr/bin/git log --follow` and `git show` when the file is in a repo, otherwise local snapshots
- Global shortcut: Carbon `RegisterEventHotKey`
- CLI: a `folio` shell script inside the app bundle that calls `open -b <bundle id>`; Settings symlinks it into `/usr/local/bin`
- Not sandboxed (folder listing, git, CLI); Developer ID signed and notarized, released on GitHub Releases

### Layout

```
Folio/
  App/          FolioApp, window and session restore, menus and shortcuts
  Document/     loading, encoding detection, file type, watcher
  Folder/       folder listing (FSEvents), sort by mtime, filter
  Reader/       WKWebView host, Swift <-> JS bridge
  Sidebar/      outline, files list, divider
  Search/       in-document search, ⌘P, folder search
  History/      git timeline, local snapshots, diff
  Annotations/  highlights and notes store
  Settings/
  Web/          bundled HTML/CSS/JS: markdown-it, highlight.js, KaTeX, renderer, virtual list
```

### Milestones

1. Reading window: open a file by double-click, drag-drop and `open`; Markdown, code, log and plain-text rendering; live reload keeping scroll; title path menu; file states (moved/deleted, empty, binary). Boards: Main, Dark, FileTypes, States.
2. Sidebar: outline, same-folder files with filter and divider, collapse, context menus, drag out. Boards: Main, Menus, DragDrop.
3. Finding: in-document search, ⌘P, folder search. Boards: Main, QuickOpen, FolderSearch.
4. Opening: welcome window, settings, default-app setup, session restore, global shortcut panel, CLI. Boards: Welcome, Settings, Launcher.
5. Reading extras: timeline, compare, annotations, frontmatter date line. Boards: Timeline, Compare, Annotate.
6. Performance pass on 10 MB files, rich-text copy, signing and release.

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
- File-updated notice: the path line under the title swaps to "● 刚刚更新" for a few seconds, no floating toast. Copy confirmations ("✓ 已拷贝路径") use the same slot.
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
- The timeline is a glass panel on the right of the window; the diff shows both line numbers, +/− counts in the header, and a 合并/并排 switch. A chip says whether the history comes from Git or local snapshots. Snapshots are taken when Folio sees the file change and live in its own data folder.
- Side-by-side compare aligns the two files; changed lines are tinted yellow, added green, removed red, and the missing side is hatched. "标出差异" turns the tint and padding off to just read two files next to each other.
- Annotations: selecting text shows a small toolbar (four highlight colors, 添加笔记, 拷贝). Notes sit in the right margin next to their highlight; the toolbar button in the window header hides them.
- Settings gain a "快速打开" group (global shortcut, install the `folio` command) and "启动时恢复上次的窗口".
- Spec only, no screen: the CLI itself, session restore, `j`/`k`/`[`/`]`/`gg`/`G`, virtualized rendering for large files, rich-text copy formats.

## Development

- Build and run: open `Folio.xcodeproj` in Xcode, or `xcodebuild -scheme Folio build`
- Tests: `xcodebuild -scheme Folio test`. `FolioTests` is hosted in the app; the rules for what gets an e2e test are in `AGENTS.md`. Besides unit tests for encoding detection, file kinds, relative times, the file watcher and folder listing, `ReaderEndToEndTests` opens real windows and checks the rendered page (Markdown features, sanitizing, outline jumps, reload keeping scroll, log tail, a deleted file coming back, links), `SearchEndToEndTests` covers ⌘F, ⌘P and folder search, and `AppEndToEndTests` covers the welcome window, settings, session restore, the recent-folders panel and the `folio` command (run for real against the test host)
- Web dependencies: the bundle in `Folio/Web/vendor` is committed, so building needs no node. After changing a dependency in `tools/web/package.json`, run `npm install && npm run build` in `tools/web`
