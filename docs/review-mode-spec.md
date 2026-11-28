# 修订模式与 Agent 审阅闭环（spec 定稿，2026-11-29）

## 目标

在已完成轻量编辑与 kani 评论（见 `docs/editing-spec.md`）的基础上，把 Folio 的 Markdown 评论升级为**类 Word 修订 / Figma 批注**的审阅工作台，并打通**“集中批注 → 一键交给任意 Agent → 感知处理中状态 → 对照确认归档”**的完整闭环。

定位边界：Folio 不试图取代 Claude Desktop 聊天内的即时预览互动，而是作为**客户端中立的本地文档 PR Review 工作台**——面向 Claude Code CLI、Codex、Cursor、Antigravity、OpenCode 等所有终端/本地 Agent，让长文档精读、批量批注、版本对照和验收发生在最好的阅读环境里。

本文沿用分工标记：

- 🤖 **Agent**：写代码、写测试、跑测试、改文档
- 🧑 **ruru**：设计取舍（第 6 节 D1–D8 均已拍板）、明暗外观与交互手感验收

---

## 现有代码里能直接用的部分

| 需要的能力 | 现有实现 | 本次用法 |
|---|---|---|
| 评论解析、写回与放置 | `Folio/Comments/KaniFormat.swift` | 保持文件格式兼容；扩展跨块首尾锚点与图片/代码块引文表达 |
| 评论状态管理与安全写盘 | `Folio/Comments/CommentThreads.swift`、`Folio/Editor/SafeWriter.swift` | 复用 `add` / `reply` / `resolve` / `reopen`、`seen`、`archived`；补齐单次批量确认与审阅基线 |
| 评论持久化存档与已读 | `Folio/Comments/CommentStore.swift` | 复用已处理存档（SQLite）和已读计数 |
| 评论输入框与卡片 UI | `Folio/Comments/CommentViews.swift`（`CommentComposer`、`ThreadCard`、`CommentsView`） | 复用 `NSPopover` 锚定弹出模式和消息行组件 |
| `AGENTS.md` 约定检测 | `Folio/Comments/CommentConvention.swift` | 扩展为同时探测 `AGENTS.md` / `CLAUDE.md`，驱动一键拷贝模板自适应 |
| CLI 评论子命令 | `Folio/CLI/CommentsCLI.swift`、`Folio/App/FolioMain.swift` | 在现有 `folio comments` 下扩展 `start` / `stop`（上报 working 状态） |
| 网页层评论叠加与桥接 | `tools/web/src/comments.js`、`Folio/Reader/PageProtocol.swift`、`Folio/Reader/WebBridge.swift` | 升级 `#kani-layer` 绘制多行圆角色块与参与者头像簇；扩展 `PageCall` / `PageMessage` |
| 选区浮条与文本锚定 | `tools/web/src/annotations.js`（`#ann-bar`、`anchor.js`） | 修订模式开启时抑制 `#ann-bar` 冲突；借鉴跨节点文本索引思路 |
| 标题栏玻璃按钮组与轻提示 | `Folio/Reader/ReaderView.swift`（`ReaderHeader`、`HeaderButton`）、`ReaderModel.showCopied` | 放置修订模式全局开关；复制 Prompt 后复用 `showCopied` 提示 |
| 外部改动监听、快照基线与时间线 diff | `Folio/Document/FileWatcher.swift`、`Folio/History/LocalSnapshots.swift`、`Folio/History/Timeline.swift` | 拷贝 Prompt 时强制记录本轮基线快照；验收闭环里自动刷新并用时间线对比“基线 vs 当前” |

---

## 不做的事（及后续待评估项）

- **不做跨进程强制唤醒外部 Agent**：不通过 AppleScript / `tmux send-keys` 模拟键盘敲字，也不绑定 Claude Code Research Preview 的 `--dangerously-load-development-channels` 启动参数，不强迫用户在终端改启动方式。
- **不把 `working` 等瞬态写入 Markdown 文件正文**：避免污染 `git diff`，避免 Agent 崩溃时在文档里残留死状态。
- **不做画布式自由矩形截图/坐标框选**：Markdown 重排后像素坐标会漂移且 Agent 无法从文本理解坐标。
- **不取代右侧栏“评论”卡片**：修订模式的页内色块、头像簇和原地浮层与右侧栏互补（关闭修订模式、或者需要浏览全文评论清单和已处理存档时，右侧栏依然可用）。
- **不做复杂自定义 Prompt 模板编辑器**：一期在设置里提供**简体中文 / 英文**两套预置模板切换即可。
- **不做私有批注（高亮/笔记）与 kani 评论的合并**：两者职责不变（笔记私有存 SQLite，评论共享写文件）。
- **后续待评估项（本期不做）**：
  1. Claude Code / Codex 的活动感知 Hook 一键配置入口（D5）；
  2. “Folio 功能必须全部支持快捷键”的约束已解除，后续单独评估哪些高频动作需要快捷键（含一键拷贝 Prompt 的快捷键，D4）。

---

## 1. 修订模式（Review Mode）

### 1.1 全局开关与视觉状态（D1、D2 已定）

- **作用域与持久化**：**应用级全局开关**（持久化到 `Prefs.Key.reviewMode`，跨窗口同步，默认关）。
- **入口**：在渲染界面右上角玻璃胶囊（`ReaderHeader`）中新增**修订模式开关**按钮（仅 Markdown 文件可用，位于编辑铅笔按钮旁），复用 `HeaderButton` 的强调色选中态；同步加入“视图 › 修订模式”菜单项和快捷键 **`⌥⌘R`**（可在 设置 › 快捷键 中修改）。
- **遵循极简原则（`AGENTS.md`）**：不新增常驻文字提示条（不写“已进入修订模式，框选文字即可评论”之类标语），靠按钮高亮 + 页面内色块/头像簇自然传达当前处于审阅态。
- **开 / 关行为对比**：

| 状态 | 页面高亮与头像簇 | 鼠标划选文本 | 右侧栏“评论”卡片 |
|---|---|---|---|
| **修订模式关闭**（默认阅读态） | **完全不显示色块和气泡**，页面彻底纯净 | 正常阅读、⌘C 复制，弹出常规 `#ann-bar`（高亮/笔记/评论/拷贝）；通过 `#ann-bar` 或右键新建评论时**自动开启修订模式**，避免建完后在页面上看不到 | 照常可用；有未读回复**或**存在 `done` 待确认评论时，标题栏评论按钮均带小圆点 |
| **修订模式开启**（审阅态） | 显示所有未归档评论的**多行圆角色块填充** + **参与者头像簇** | 隐藏常规 4 按钮 `#ann-bar`，改为在选区旁弹出不抢焦点的单按钮“评论”气泡（D7），不干扰 ⌘C 复制与双/三击阅读 | 照常同步，可看全文列表、已处理存档和整篇拷贝 |

- **切换与互斥**：
  - 切到源码编辑模式（⌘U）或进入对比/时间线 diff 视图时，自动暂停页内修订浮层（保持开关记忆，切回渲染视图后自动恢复）。

### 1.2 划选评论触发、元素锚定与防误触（D6、D7 已定）

- **文本划选触发（D7）**：
  - 现有 `CommentComposer` 是 `.transient` `NSPopover` 且 `onAppear { focused = true }`，若松手直接弹框并抢焦点，`⌘C` 会发给空 `TextEditor` 而无法复制原文，双击选词 / 三击选段也会误弹输入框。因此：
  - 修订模式下划选文本松手后，隐藏常规 4 按钮 `#ann-bar`，在选区旁弹出**不抢焦点的单按钮“评论”气泡**（DOM 悬浮按钮，无其他工具项）；用户继续按 `⌘C` 可原生复制选区，双击/三击阅读不受打扰。点击该按钮（或右键“评论…”、`⌘⇧M`）再弹出 `CommentComposer`。
  - 选区折叠（点击空白、按 `Esc`）或页面滚动时，“评论”气泡随之消失。
- **图片 / 代码块整块锚定**：
  - 独立图片没有自己的 `data-line`（Markdown inline token 无行号映射），实际锚定到其所在 `<p data-line="…">` 块；代码块直接锚定到 `<div class="codeblock" data-line="…">`。
  - 修订模式下，当划选覆盖整块代码块，或点击图片 / 代码块右上角的评论触发点（或右键“评论…”）时，评论锚定到对应块的 `data-line`，色块高亮完整包住该 `<img>` 或 `.codeblock` 外框。
- **防误触与键盘兼容**：
  - 弹出输入框前保持页面文本选区可见；按 `Esc` 或点击空白处立即关闭输入框。
  - 单击（未拖动产生选区）落在已有评论色块上时，触发打开该评论浮层，不弹新建触发器或输入框；点击源在已有头像簇、链接、代码块复制按钮上时不触发新建。

### 1.3 选区色块填充（替代纯下划线）

当前 `tools/web/src/comments.js` 使用 `CSS.highlights` 绘制下划线，WebKit 的 `::highlight()` 不支持圆角与外扩 padding。修订模式下改为**几何矩形绘制层**：

- **绘制机制**：
  - 在 `#kani-layer` 内分两层：`#kani-marks`（**`z-index` 在正文 `.md` 之上**、`pointer-events: none`）放色块；`#kani-pins`（更顶层）放可点击的参与者头像簇。色块放在文字上层是因为 `<pre>` 代码块（`--code-bg`）、表格与引用块自带不透明背景色，放文字下层会被遮挡看不见。
  - **文本选区**：对定位到的 DOM `Range` 调用 `range.getClientRects()` 获取每一行矩形：
    1. 过滤掉宽或高为 0 的碎片矩形；
    2. 合并同一行内水平相接或微重叠的矩形：判定条件为**垂直方向存在明显重叠**（重叠高度 > 较矮矩形高度的 30%），而非固定像素阈值，以兼容行内代码、上下标和 KaTeX 行内公式导致的行高差异；
    3. 每个行矩形左右各外扩 `3px`、上下各外扩 `1.5px`，绘制带 `border-radius: 4px` 的绝对定位 `div`。
  - **图片 / 代码块整块**：直接取对应 `<img>` 或 `.codeblock` 的 `getBoundingClientRect()` 绘制圆角描边 + 轻底色遮罩。
  - **重算时机**：对 `.md` 挂载 `ResizeObserver`（自动覆盖窗口 `resize`、`setStyle` 字体/栏宽变化、图片异步加载、KaTeX / Mermaid 异步渲染、Web 字体加载完成等所有布局变动），并监听 `.md` 内图片 `load` 事件，统一经 `requestAnimationFrame` 合帧重算坐标；不修改正文 DOM 文本节点，确保复制、搜索、大纲和选区坐标零污染。
- **视觉状态（明暗两套语义色）**：
  - **`open`（待处理）**：暖琥珀半透明填充（浅色模式可配合 `mix-blend-mode: multiply` 保持文字锐利，约 `rgba(217, 155, 58, 0.22)`；暗色模式用低透明遮罩约 `rgba(217, 155, 58, 0.26)`，在普通背景与代码块 `--code-bg` 上均清晰可见），区别于私有高亮的黄/绿/蓝/粉四色。
  - **`done`（Agent 已处理，待确认）**：低饱和中性淡灰填充 + 轻虚线底边，视觉后退但仍可点击验收。
  - **激活 / 展开浮层态**：填充略加深（约 +10% 不透明度），对应头像簇加 `1.5px` 强调色描边。
  - **多条评论重叠同一行**：多层半透明自然叠加；点击重叠区时优先命中对应头像簇或最新一条评论。

### 1.4 选区精准度与 Agent 可读性（跨块 / 元素锚定升级，D6 核心要求）

核心硬指标：**（1）页面上的色块框选与用户实际所选完全一致；（2）写进文件的 `<!-- kani -->` 块让 Agent 一眼看懂这条评论归属哪段选区、不会改错地方。**

- **文件内 `>` 引文规则（100% 向后兼容现有 kani 语法）**：
  - **严格单行 `>`**：每个评论块最多只写一行 `> …`（禁止多行 `>`，因为旧版 `KaniFormat` 解析器只认首行 `>` 为引文，第二行 `>` 会被误读成作者为“未知”的消息）。
  - 评论块始终紧跟在**选区结尾所在的最外层 Markdown 块**后面（沿用 `KaniFormat.place`，不破坏列表、表格、代码块、frontmatter 结构）。
  - **短选区（≤ 80 字，单块与跨块相同）**：原样写入 `> <完整选区文本>`（换行压成单个空格）；跨块短选区靠下方 `findQuote` 第 4 步向上回溯还原完整跨块 `Range`。
  - **长选区（> 80 字，单块与跨块相同）**：采用**首尾锚点形式**：`> <开头最多 36 字> … <结尾最多 36 字>`，分隔符固定为**前后各带一个空格的 ` … ` 且两侧均非空**（与中文正文常见 `……` 及旧版 `KaniFormat.quote` 79 字末尾截断 `…` 明确区分）。改写后的 `KaniFormat.quote` **不再生成**旧式末尾 `…` 截断，旧格式仅保留只读兼容。开头（例如被选中的标题）和结尾（例如最后一句正文）均完整保留在引文里，Agent 读 Markdown 时能一眼划定起止边界，页面端也能精确还原跨块 `Range`。
  - **图片整块评论**：评论块放在图片所在 `<p>` 块之后，引文写成 `> [图片: <alt 或文件名>]`（优先用非空 `alt`；同段多图且 `alt` 为空或重名时使用 `src` 文件名或 `<alt> (<文件名>)` 区分）。
  - **代码块整块评论**：评论块放在代码块之后，引文写成 `> [代码: <语言> <首行非空代码截断>]`（无语言标注时省去 `<语言>`；首行非空代码截断上限 **48 字符**，确保整行引文不超过 80 字符），Agent 明确知道评论针对紧邻上方的整段代码块，页面端直接命中 `.codeblock` 外框。
- **页面端定位算法（`findQuote` 升级）**：
  1. 命中 `[图片: …]` 时，在锚点前紧邻的 `<p>` 块内查找 `<img>`（同段多图时按 `alt` 或 `src` 文件名精确匹配，未命中则回退该段首张 `<img>`）并绘制外框高亮；命中 `[代码: …]` 时，定位锚点前紧邻的 `.codeblock` 并绘制外框高亮；
  2. 普通引文先在锚点紧邻的前一个块内做空白无关精确匹配；
  3. **向后兼容旧截断引文（只读）**：若引文以 `…` 结尾且后面无内容（旧版 `KaniFormat.quote` 截断格式），去掉末尾 `…` 按前缀匹配；
  4. **跨块与首尾锚点匹配**：若引文含 ` … `（前后各一空格）且分隔符两侧均非空，或单块内未匹配到（含跨块短选区），则从锚点块起**向上回溯最多 8 个兄弟块**建立连续文本索引（复用 `annotations.js` 的 `TreeWalker` 偏移映射）：短选区直接做整体匹配，首尾锚点用左侧开头片段定位 `start`、用右侧结尾片段定位 `end`，构造完整的**跨多块 DOM `Range`**（例如同时准确高亮 H2 标题 + 下方三行正文）。若选区跨越超过 8 个块导致开头片段落在回溯窗口之外，则**只高亮回溯窗口（及锚点块）内能匹配到的结尾片段，不标“原文已改动”**；
  5. 若原文已被 Agent 大幅改写导致完整文本及结尾片段均无法匹配：在锚点块旁照常放头像簇，卡片顶部保留“原文已改动”提示。
- **选区落点校验与 `endLine` 归一化**：
  - 前端发送 `PageMessage.comment` 时同时传递选区起止块行号（`startLine` / `endLine`）和元素类型（`text` / `image` / `code`），评论块插入在 `endLine` 对应的块之后（修复当前 `comments.js` 仅取 `startContainer` 行号导致跨块评论插在首块后面的问题）。
  - **`endLine` 归一化**：三击选段或拖到行尾换行处时，WebKit 常把 `range.endContainer` 放在下一块的 offset 0，直接取 `endContainer.closest('[data-line]')` 会错误拿到下一块。规定：当 `endOffset === 0` 且终点处于所在 `[data-line]` 块的起始位置时，回退到选区内最后一个实际文本节点所在的 `[data-line]` 块（若为前一个兄弟块则取其 `data-line`）。

### 1.5 参与者头像簇（Avatar Cluster，D8 已定）

- **形态与停靠位置（D8）**：
  - 胶囊形悬浮按钮（高 `24px`，左右圆角），内含去重后的参与者头像列表。
  - **默认停靠在正文右侧边距**，垂直对齐高亮选区首行（延续现有 `.kani-bubble` 的右侧边距布局与同行向下避让堆叠逻辑），不压住正文；仅当窗口过窄、右侧边距不足时才退化为贴齐文本右边界内侧。
- **参与者解析**：
  - 提取该 thread 的 `messages` 中所有去重后的 `author`（按首次出现顺序，通常用户在左、Agent 在右；超过 3 人时显示前 2 个 + `+N`）。
  - **用户头像**：macOS 本地读取当前登录用户头像（`CBIdentity` / 系统用户图片，缓存为小尺寸 PNG/data URL 传给 WebView），读取失败或非本人作者时降级为强调色圆形首字母。
  - **Agent 头像**：内置精简品牌 SVG 图标与底色映射（按作者名小写前缀匹配）：
    - `claude*` → 暖橙底 + 星芒图标
    - `codex*` / `openai*` → 深灰/黑底 + 几何图标
    - `gemini*` / `antigravity*` → 蓝紫底 + 四芒星图标
    - `cursor*` → 靛蓝底 + 光标图标
    - 其他未知 Agent → `Palette.agentChange` 紫底 + 首字母
- **状态徽标**：
  - **有未读回复**：胶囊右上角小圆点（强调色）。
  - **Agent `working` 中**：对应 Agent 头像外圈柔和呼吸脉冲动画（低功耗 `opacity/scale`）。
  - **`done` 待确认**：胶囊末尾附小勾标（✓），提醒用户验收。

### 1.6 原地展开评论浮层（D3 已定）

- **触发**：点击头像簇或点击已高亮的选区色块，页面发送 `PageMessage.commentClicked(id: String, rect: CGRect)`（携带头像簇或命中点的视口坐标）。
- **承载方式**：**原生 SwiftUI `NSPopover`**（复用 `CommentComposer` 的锚定、坐标系翻转和原生中文输入法；点击空白处由 `.transient` 自动收起）。
- **滚动自动收起**：由于 AppKit `.transient` `NSPopover` 不会随 `WKWebView` 滚动自动关闭，需自行实现——前端监听 `window` 滚动事件，当页面滚动偏移变化超过防抖阈值（如 `8px`）时向 Swift 发送 `PageMessage.dismissCommentPopover`，Swift 立即关闭当前展开的 `CommentPopover` 与 `CommentComposer`。
- **浮层卡片内容**（320 pt 宽，暗/浅色自适应毛玻璃卡片）：
  - **顶部引文条**：左侧细竖线 + 最多 2 行截断的原文引用（若原文已改动则带轻提示）。
  - **消息流**：每条消息展示头像、作者名、相对时间、正文（支持文本选中拷贝）；若某 Agent 正在处理本条评论，在消息流末尾展示 `● <Agent名>  now  Working...` 动态占位行（见第 3 节）。
  - **右上角操作**：
    - `✓`（`open` 时标记已处理并归档；`done` 时变为底部高亮“确认”主按钮）；
    - **拷贝给 Agent** 图标按钮（单条复制，见第 2 节）；
    - `⋯` 菜单（拷贝讨论文本、删除…）；
    - `×` 关闭浮层（`Esc` 亦可关闭）。
  - **底部操作区**：
    - `open` 态：原生输入框（占位符“回复…”）+ 发送按钮（`⌘↩` 发送）。
    - `done` 态（待确认）：**确认**（主按钮，移出文件并存档）/ **重新打开**（次按钮，改回 `open`）/ **查看改动**（跳时间线对比本轮基线，见第 4 节）。

### 1.7 验收标准（修订模式）

- [ ] 标题栏胶囊开关、菜单项、`⌥⌘R` 都能全局切换修订模式并跨窗口记忆；关闭时页面内完全不显示色块和气泡；关闭态通过 `#ann-bar` 建评论时自动开启修订模式；开启时无多余文字标语。🧑
- [ ] 修订模式下划选后只出现不抢焦点的“评论”气泡，`⌘C` 复制、双击选词、三击选段均不受影响，点气泡才弹输入框；三击选段 `endLine` 正确落在当前段而非下一块（JS unit + 手动）。
- [ ] 修订模式下划选单行文字、跨块文字（标题 + 3 行正文）、整块代码、独立图片（含同段多图）：发送后评论块落在 `endLine` 对应块之后；多行呈圆角色块填充且在代码块 `--code-bg` 上清晰可见；跨块选区（` … ` 首尾锚点）及旧版截断 `…` 引文均能准确还原，且图片/KaTeX/Mermaid 异步加载后色块位置自动对齐（Swift unit + JS unit + 手动）。
- [ ] 参与者头像簇正确去重展示用户系统头像与 Agent 图标（覆盖 `claude` / `codex` / `gemini` / `cursor`），相邻评论不互相遮挡且不压正文。🧑
- [ ] 点击头像簇在选区附近弹出原生 `NSPopover` 浮层，中文输入法回复、⌘↩ 发送、Esc 关闭、滚动页面自动收起手感稳定，明暗两套外观协调。🧑
- [ ] 修订模式下常规 `#ann-bar` 不与评论触发冲突；复制（⌘C）、搜索、大纲仍完全不受色块层影响（JS unit）。

---

## 2. 一键拷贝 Prompt 给 Agent

### 2.1 入口与粒度（D4 已定）

不强绑定任何特定 Agent 进程，通过极短、结构化的 Prompt 让用户 `点击复制 → ⌘Tab → ⌘V ↩` 完成交接：

1. **文档级主入口（最常用）**：
   - 位置：右侧栏“评论”卡片标题行右侧按钮（存在 `open` 评论时可用）；“格式”菜单项“拷贝待处理评论给 Agent”（快捷键**先不设默认，后续评估**）。
   - 动作：汇总当前文档所有 `status == .open` 的评论，按当前设置语种生成 Prompt 写入剪贴板，记录本轮对比基线（见第 4 节），并调用 `model.showCopied("已拷贝 N 条评论指令")`。
2. **单条评论级次入口**：
   - 位置：原地 `NSPopover` 浮层右上角 & 右侧栏 `ThreadCard` 头部操作按钮。
   - 动作：仅针对当前这条评论生成 Prompt，记录本轮对比基线，提示 `"已拷贝 #a3f9 评论指令"`（简写块提示 `"已拷贝第 N 行评论指令"`）。

### 2.2 文件路径填充规则

- **统一使用完整绝对路径**（经 `url.resolvingSymlinksInPath().standardizedFileURL.path` 规范化，如 `/Users/ruru/Developer/personal/Folio/docs/editing-spec.md`）。
- 原因：Folio 无法预知用户粘贴目标 Agent 的当前工作目录（例如文档在 git worktree，而终端 Agent 开在主检出目录）；相对路径会让 Agent 改错另一份检出，完整绝对路径在任意仓库、worktree、非 git 目录以及各类 Agent 文件工具中均零歧义。

### 2.3 预置中/英双语模板与自适应约定检测（D4 已定）

在 **设置 › 通用 › 编辑**（评论作者名下方）新增 **“拷贝给 Agent 的指令语言”**：预置 **简体中文（默认）** 和 **English** 两档（`Prefs.Key.commentPromptLanguage`）。

Prompt 刻意保持**极短**，不把评论全文刷进剪贴板。

- **约定文件探测（`AGENTS.md` / `CLAUDE.md` 任一命中）**：
  - 在仓库/worktree 根目录（非 git 目录则在当前文件同目录）依次检查 `AGENTS.md` 与 `CLAUDE.md`；**任一文件**包含 kani 约定（标题 `## 文档里的评论（kani）` 或 `<!-- kani #<id>`）即判定为“已有约定”，并记住命中的文件名（如 `AGENTS.md` 或 `CLAUDE.md`）。
  - 即使判定“已有约定”，短模板里仍明示约定所在文件名（例如 Claude Code 默认只读 `CLAUDE.md` 而不读 `AGENTS.md`，指明文件名可确保任意 Agent 都能找到规则）。
- **评论清单格式规则**：
  - **常规评论（≤ 10 条）**：逐个列出 `#id`（如 `#a3f9、#b2c1`）；
  - **简写块（`<!-- kani: … -->`，无 4 位 id）**：写成 `第 N 行的 kani 评论`（中文）/ `the kani comment at line N`（英文），混排时写成 `#a3f9、第 42 行` / `#a3f9, line 42`（对应 CLI 的 `~N`）；
  - **超过 10 条 open 评论**：折叠写成 `全部 N 条 open 的 kani 评论` / `all N open kani comments`，不逐个罗列 id。
- **可选 Working 上报提示**：
  - 复用 `Folio/Settings/CommandLineTool.swift` 的 `CommandLineTool.points(CommandLineTool.defaultLink, to: CommandLineTool.script)` 判定本机是否已安装 `folio` CLI（即 `/usr/local/bin/folio` 指向本 app 内置脚本；该判定仅代表已安装，不保证 `/usr/local/bin` 必然在任意 Agent 的 `PATH` 里，作为轻量提示可接受）。已安装时在 Prompt 末尾附一句极短提示，引导 Agent 在处理前调用 `folio comments start`；未安装时省略，避免 Agent 浪费一次 `command not found` 调用。
- **简体中文模板（默认）**：
  - 已有约定（多条 / 单条 / 超 10 条）：
    ```text
    处理 /Users/ruru/Developer/personal/Folio/docs/editing-spec.md 里的 3 条 kani 评论（#a3f9、#b2c1、第 42 行），改完后回复对应评论并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。
    ```
    ```text
    处理 /Users/ruru/Developer/personal/Folio/docs/editing-spec.md 里的 kani 评论 #a3f9，改完后回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。
    ```
    ```text
    处理 /Users/ruru/Developer/personal/Folio/docs/editing-spec.md 里的全部 14 条 open 的 kani 评论，改完后逐条回复并标为 done（约定见 AGENTS.md 的「文档里的评论（kani）」）。
    ```
  - 尚无约定（自动附最小完整规则，零配置可用）：
    ```text
    处理 /Users/ruru/Developer/personal/Folio/docs/editing-spec.md 里的 3 条 kani 评论（#a3f9、#b2c1、#9f04）。
    规则：文件中 `<!-- kani #id open ... -->` 是评论块；按评论修改正文后，在 `-->` 前加一行 `@<你的名字>: <回复>`（多行续行不以 `@` 或 `>` 开头，正文含 `-->` 写成 `--\>`），并把首行 `open` 改为 `done`，不要删除评论块。
    ```
  - 已安装 `folio` CLI 时追加一行：
    ```text
    开始前可运行 `folio comments start /Users/ruru/Developer/personal/Folio/docs/editing-spec.md --as <你的名字>` 标记处理中。
    ```
    （单条复制且该评论有 4 位 id 时附带对应 `<id>`；简写块省略 id 走文档级标记。）
- **English 模板**：
  - 已有约定（多条 / 单条 / 超 10 条）：
    ```text
    Address the 3 open kani comments (#a3f9, #b2c1, line 42) in /Users/ruru/Developer/personal/Folio/docs/editing-spec.md, then reply to each and mark them done (see "文档里的评论（kani）" in AGENTS.md).
    ```
    ```text
    Address kani comment #a3f9 in /Users/ruru/Developer/personal/Folio/docs/editing-spec.md, then reply and mark it done (see "文档里的评论（kani）" in AGENTS.md).
    ```
    ```text
    Address all 14 open kani comments in /Users/ruru/Developer/personal/Folio/docs/editing-spec.md, then reply to each and mark them done (see "文档里的评论（kani）" in AGENTS.md).
    ```
  - 尚无约定：
    ```text
    Address the 3 open kani comments (#a3f9, #b2c1, #9f04) in /Users/ruru/Developer/personal/Folio/docs/editing-spec.md.
    Convention: `<!-- kani #id open ... -->` blocks are comments; after updating the text, append `@<your-name>: <reply>` before `-->` (don't start continuation lines with `@` or `>`, escape `-->` as `--\>`) and change `open` to `done` without deleting the block.
    ```
  - 已安装 `folio` CLI 时追加一行：
    ```text
    Before starting, run `folio comments start /Users/ruru/Developer/personal/Folio/docs/editing-spec.md --as <your-name>` to show working status.
    ```
- **未保存编辑态处理**：
  - 源码编辑模式下新建的评论只留在内存 buffer 中（尚未写盘），若不保存 Agent 在磁盘上找不到对应 id。规定：拷贝 Prompt 时若 `session.isDirty`，**自动先执行保存，再写入剪贴板并记录基线**；若自动保存失败，弹出保存错误提示并中止拷贝。

### 2.4 验收标准（一键拷贝）

- [ ] 在 git 仓库、git worktree、非 git 目录三种路径下，均输出规范化后的完整绝对路径（Swift unit）。
- [ ] `AGENTS.md` 有约定 / `CLAUDE.md` 有约定 / 均无约定 × 简体中文 / English × 单条 / 多条 / 超过 10 条 / 含简写块（`第 N 行`）× `folio` CLI 已装/未装组合下，输出 Prompt 符合规范（Swift unit）。
- [ ] 仅包含 `open` 状态评论，不把 `done` 待确认的评论混入；源码编辑态有未保存改动时自动先保存再拷贝（Swift unit）。
- [ ] 实测将中/英两种 Prompt 粘贴给 Claude Code CLI 或 Codex，均能准确识别选区、修改正文、署名回复并标 `done`。🧑

---

## 3. Agent 正在运行（Working）感知（D5 已定）

### 3.1 核心架构原则：侧车状态、单条目单文件，绝不污染 Markdown

`working` 是瞬态运行信息，**绝不写入 Markdown 文件**，统一落在本地缓存目录：

```text
~/Library/Caches/Folio/activity/<path-sha256>/<agent>-<threadId|doc>.json
```

- **路径归一化**：Folio 与 CLI 两端在计算 `<path-sha256>` 前，**必须**先对文档路径执行 `resolvingSymlinksInPath().standardizedFileURL.path`（解决 `/tmp` 与 `/private/tmp` 等符号链接不一致问题）。
- **单条目单文件**：每条 `(agent, threadId|doc)` 状态独占一个极小 JSON 文件（原子写盘），避免多 Agent 并发读-改-写同一文件导致丢更新；`<agent>` 过滤为安全文件名字符（小写字母/数字/`-`/`_`）。
- 单文件数据结构（体积 < 300 B）：

```json
{
  "file": "/Users/ruru/Developer/personal/Folio/docs/editing-spec.md",
  "agent": "claude",
  "threadId": "a3f9",
  "action": "working",
  "pid": null,
  "startedAt": 1795881200
}
```

- `threadId` 为具体的 4 位评论 ID 时，文件名为 `<agent>-<id>.json`，表示正在处理**某一条评论**；为 `null` 时，文件名为 `<agent>-doc.json`，表示正在查看/编辑**整篇文档**（文档级状态）。
- **简写块处理**：无 4 位 id 的简写块（`<!-- kani: … -->`，CLI 记为 `~N`）会因上方增删行导致行号漂移，因此**只支持文档级 `start`**（CLI 收到 `~N` 时自动按文档级 `doc` 写入，不创建 `~N` 文件名条目；按 §3.4 文档级状态已覆盖该文档所有 `open` 评论的浮层与头像簇）。
- Folio 用轻量的 `CommentActivity`（在有打开的 Markdown 窗口时监听 `~/Library/Caches/Folio/activity/`，通过 FSEvents 或文档对应子目录监听）订阅状态变化，聚合更新 `Pane.comments.working` 并推送给 WebView。

### 3.2 一期信号来源：CLI 显式上报（零侵入，Hook 留作后续评估）

一期通过 `Folio/CLI/CommentsCLI.swift` 新增两个极轻子命令（**不做 Hook 一键配置**，保持零侵入）：

```bash
folio comments start <文件> [id] [--as <名字>] [--pid <pid>]
folio comments stop  <文件> [id] [--as <名字>]
```

- **`--pid` 仅显式传入时记录**：默认不写 PID（`pid: null`），**绝不默认取 `getppid()`**（因为 `folio` 脚本用 `exec` 启动，父进程是 Agent 每次 Bash 工具调用创建的短命 shell，命令结束即退出，取 `getppid()` 会导致 3 秒内自灭）。仅当调用方拥有长生命周期进程并显式传入 `--pid <pid>` 时才启用进程探活。
- **续期语义**：对同一 `(文件, agent, id|doc)` 再次执行 `folio comments start` 即视为**刷新/续期**，覆盖写入最新 `startedAt` 时间戳。
- **`stop` 清除范围**：
  - 指定 `[id]` 时：仅删除该 `agent` 在该文件对应 `id` 的条目文件；
  - 省略 `[id]` 时：删除该 `agent` 在该文件下的**全部**条目文件（包含文档级 `doc` 及该 agent 的所有 thread 级条目）。
- **`reply` / `resolve` 顺手清理**：执行 `folio comments reply <文件> <id>` 或 `folio comments resolve <文件> <id>` 时，顺手删除该 `id` 对应的 thread 级 `working` 文件，**不清除**文档级（`threadId == null`）条目（因为 Agent 可能还在继续处理同一文档的下一条评论）。
- **一期触发预期**：安装 `folio` CLI 后，一键拷贝 Prompt 会附带 `folio comments start` 引导，`CommentConvention.swift` 的约定文本里也会补充说明；但一期 Working 感知仍属 **best-effort（依赖 Agent 具备终端执行能力并执行 `start`）**，免 Prompt 的全自动 Hook 上报留作二期评估（D5）。

### 3.3 防僵尸与自动消解（保证绝不卡死在 `Working...`）

1. **显式 PID 探活（仅 `pid != null`）**：仅对显式传入 `--pid` 的活跃条目，Folio 每 `3 s` 执行 `kill(pid, 0)`（非沙盒直接可用）；进程已退出则立即删除该条目文件。未传 `--pid` 的条目不做 PID 探活。
2. **文件变更自动消解**：当 `FileWatcher` 检测到该文档被写入，且某条 `threadId` 出现了 **`author != Prefs.commentAuthor` 的新回复**，或状态变为 **`done`** 时，Folio 自动删除该 `threadId` 对应的 `working` 条目文件（即使 Agent 忘了调 `stop`）。当文档内已无任何 `open` 评论且本轮写入包含 Agent 改动/标 `done` 时，顺手清除该文档的文档级 `working` 条目。
3. **超时兜底**：单条 `working` 记录超过 `10 分钟` 未经再次 `start` 刷新（`now - startedAt > 600 s`），自动过期隐藏并清理对应条目文件。

### 3.4 UI 呈现

- **文档级 `working`（`threadId == null`）的展开规则**：
  - 文档级条目同时视为**“该文档所有 `open` 评论都在处理中”**，作用于文档路径副行**以及**每条未处理的 `open` 评论的头像簇和浮层占位行（因此多条一键拷贝引导的 `folio comments start <文件> --as <名字>` 在浮层与头像簇上也能立刻看到 `Working...`）。
  - 一旦某条评论在本轮被 Agent 新增回复（`author != Prefs.commentAuthor`）或状态变为 `done`，该条评论立刻停止继承该文档级 `working` 展示（在 `CommentActivity` 内存记录本轮已完成的 thread id，文档级条目本身仍按 §3.3 规则保留到全部完成 / `stop` / 超时）。
- **原地 `NSPopover` 浮层 & 右侧栏卡片**：当某条评论存在 thread 级 `working` 或继承了活跃的文档级 `working` 时，在消息列表末尾追加一条动态占位行：
  - 左侧：Agent 品牌色呼吸圆点（`6 pt`，平滑透明度脉冲）
  - 标题行：`<Agent 名称>   now`
  - 正文行：次要色 `Working...`
- **页内头像簇**：对应 Agent 头像外圈呈现轻呼吸环；若原本只有用户自己发言、Agent 尚未回复，临时在头像簇右侧补上该 Agent 的呼吸头像。
- **文档路径行**：当存在文档级 `working`（`threadId == null`）时，在 `TitleButton` 路径副行轻展示 `● Claude 正在处理…`，不新增额外横幅或状态栏。

### 3.5 验收标准（Working 感知）

- [ ] 运行 `folio comments start <文件> <id> --as claude`（不传 `--pid`）后，0.5 s 内 Folio 对应头像簇和浮层出现 `Working...` 且超过 5 s 不会自灭；再次 `start` 刷新 `startedAt`；运行 `reply` / `resolve` 清除该条但不清文档级；运行 `stop`（不带 id）清除该 agent 全部条目（Swift unit）。
- [ ] 运行文档级 `folio comments start <文件> --as claude`（不带 id，含简写块传入 `~N` 自动归为文档级）后，路径行以及文档内所有 `open` 评论的头像簇与浮层均出现 `Working...`；其中某条收到非本人回复或标 `done` 后，该条立即退出 `Working...` 而其余 `open` 评论保持不变（Swift unit）。
- [ ] 显式传入 `--pid <已退出PID或被杀子进程PID>` 时，3–4 s 内 `Working...` 自动消失，不残留死状态；通过符号链接路径（如 `/tmp/...` vs `/private/tmp/...`）与多 Agent 并发 `start` 均能正确命中且不丢条目（Swift unit）。
- [ ] `working` 状态下仅在 `~/Library/Caches/Folio/activity/` 下产生状态文件，目标 Markdown 文件内容字节完全不变、`git status` / `git diff` 无任何多余变更（Swift unit）。

---

## 4. 验收闭环（Agent 改完 → 对照 → 确认归档）

把现有的 `FileWatcher`、`LocalSnapshots`、时间线 diff、`CommentStore` 存档串联成一条顺手的验收流：

1. **派发记基线**：
   - 用户点击“一键拷贝 Prompt”（整篇或单条）时，Folio 调用 `LocalSnapshots.shared.note(url, text: currentText, force: true)`（增加**不合并保护**：强制基线快照既不覆盖 60 秒内的上一条快照，也不被后续 60 秒内的普通快照合并删除），并在当前 `CommentThreads` 中记下该基线快照的 `(hash, taken)`；
   - 这样无论文档是否受 Git 跟踪，都精确锚定“交给 Agent 前那一刻”的原文，既不会混入用户此前未提交的改动，也不会被 Agent 快速写入合并掉。
2. **到达感知**：
   - Agent 改完文档并回复/标 `done` 后，`FileWatcher`（80 ms 防抖）自动刷新渲染页并保持当前阅读位置（`preserve: true`）；
   - 该条评论的 `working` 状态按 §3.3 规则自动消除；
   - 若 Agent 新增回复**或**将状态改为 `done`（即使未附回复），标题栏评论按钮均亮起提示圆点；页内高亮色块自动切换为低饱和待确认态，头像簇出现 `✓` 徽标。
3. **原地验收**：
   - 用户点击头像簇展开原生 `NSPopover` 浮层，查看 Agent 回复；
   - 浮层提供轻巧的**“查看改动”**入口（`done` 态固定显示；`open` 态当 `quoteMissing` 或文档相对基线有变动时也显示），点击打开时间线并**直接选中本轮基线快照对比当前文件**（若本会话无基线快照则回退到最近一次快照 / Git HEAD），避免盲点确认。
4. **确认 / 打回**：
   - 点 **确认**：从 Markdown 文件里移除该 `<!-- kani -->` 块，完整讨论存入 `CommentStore`（SQLite 存档），页内色块与头像簇立即消失；
   - 点 **重新打开**：将 `done` 改回 `open`，输入框自动聚焦，用户可以继续追评，随后再次一键拷贝交给 Agent。
5. **整篇收尾**：
   - 若文档有多条 `done` 评论，右侧栏“评论”卡片底部提供“全部确认（N）”的批量收尾操作；
   - **单次原子写入**：`resolveAllDone()` 在单次 `apply("全部确认")` 中一次性移除所有 `done` 评论块（一次 `SafeWriter.save`、编辑态一次撤销步骤），并在单次 SQLite 事务中批量写入 `CommentStore` 存档；
   - 全部确认后，Markdown 文件干净无残留注释块，可直接提交 Git。

### 验收标准（验收闭环）

- [ ] 拷贝 Prompt 后记录基线快照，60 s 内写入新版本不会把基线合并掉；“查看改动”精确展示“基线 vs 当前” diff；“全部确认（N）”只触发一次写盘与一次撤销步骤（Swift unit）。
- [ ] 按 `AGENTS.md` 原则保留 1 条核心主流程 E2E + 真实文档手动验收：开启修订模式 → 划选 2 处评论（含 1 处跨块或代码块）→ 一键拷贝 Prompt → 粘贴给终端里的 Claude Code → 在 Folio 看到 `Working...` → 自动刷新看到回复与 `done` → 点击浮层“查看改动”核对本轮 diff 并点“确认” → 文件内评论块清空、已处理存档里可找回并能重新打开。🤖 / 🧑

---

## 5. 代码模块改动与里程碑

### 5.1 涉及改动清单

| 层级 | 文件 | 改动内容 |
|---|---|---|
| **Web 前端** | `tools/web/src/comments.js` | 新增 `setReviewMode(bool)`；关闭态清空色块与气泡；`#kani-marks` 置于正文上层绘制多行圆角色块（垂直重叠合并）与图片/代码块外框高亮；`ResizeObserver` + 图片 `load` 重算；跨块 `findQuote`（` … ` 首尾锚点 + 旧 `…` 兼容 + 同段多图匹配）；`endLine` 归一化；`#kani-pins` 参与者头像簇（右侧边距停靠，D8）；划选后弹不抢焦点的“评论”气泡（D7）；滚动超阈值发 `dismissCommentPopover` |
| | `tools/web/src/annotations.js` | 修订模式开启时抑制常规 `#ann-bar` 弹出 |
| | `tools/web/src/main.js` | 暴露 `Folio.setReviewMode` |
| | `Folio/Web/style.css` | 色块填充（浅色 multiply / 暗色遮罩，确保代码块 `--code-bg` 上清晰）、元素外框高亮、头像簇胶囊、呼吸动画的明暗两套样式 |
| **桥接协议** | `Folio/Reader/PageProtocol.swift`、`WebBridge.swift` | `PageCall` 新增 `.setReviewMode(Bool)`；`setComments` payload 增加 `authors`、`working`、`userAvatar`；`PageMessage.comment` 增加 `endLine` / `kind`；`PageMessage.commentClicked` 增加点击锚点 `rect`；新增 `PageMessage.dismissCommentPopover` |
| **Swift 评论核心** | `Folio/Comments/KaniFormat.swift` | 改写 `KaniFormat.quote`（≤ 80 字原样、> 80 字用单行 ` … ` 首尾锚点，不再生成旧式末尾 `…` 截断）、图片/代码块结构化引文、`reopenLine` 适配首尾锚点 |
| | `Folio/Comments/CommentThreads.swift` | 接入 `working` 状态；工具栏圆点条件改为 `hasUnread \|\| !pending.isEmpty`；新增 `copyPrompt(threadID:)`（含编辑态自动保存与基线记录）与单次写入 `resolveAllDone()`；顺手修复 `refresh` 中 `first` 判断的 bug |
| | `Folio/Comments/CommentPrompt.swift`（新） | 一键拷贝 Prompt 构造器（完整绝对路径、`AGENTS.md`/`CLAUDE.md` 约定探测、简体中文/English 双语模板、简写块 `第 N 行`、超 10 条折叠、转义规则、复用 `CommandLineTool.points` 检测 CLI 并按需附 `start` 提示） |
| | `Folio/Comments/CommentAvatars.swift`（新） | 读取并缓存 macOS 用户系统头像 + 内置主流 Agent 品牌 SVG 图标 |
| | `Folio/Comments/CommentActivity.swift`（新） | 侧车目录监听、路径 `resolvingSymlinksInPath` 哈希、单条目单文件读写、文档级条目展开覆盖所有 `open` 评论并按条消解、显式 `--pid` 探活、非本人回复/`done` 自动消解与超时清理 |
| | `Folio/Comments/CommentViews.swift` | 新增原地 `CommentPopover`（原生 `NSPopover`，支持滚动关闭）、`Working...` 占位行、头像渲染、单条/整篇拷贝按钮、确认与“查看改动”入口 |
| **历史与对比** | `Folio/History/LocalSnapshots.swift`、`Folio/History/Timeline.swift` | `LocalSnapshots` 支持强制基线快照不被 60 s 合并规则覆盖/删去；`Timeline` 支持直接以指定基线快照打开对比 |
| **UI 与设置** | `Folio/Reader/ReaderView.swift`、`ReaderModel.swift`、`Pane.swift`、`FolioApp.swift` | 标题栏全局修订开关、关闭态新建评论自动开启修订模式、菜单项、文档级 `working` 路径行轻提示、跳时间线基线对比 |
| | `Folio/Settings/Prefs.swift`、`SettingsView.swift`、`Shortcuts.swift` | 新增 `reviewMode`（应用级全局记住）、`commentPromptLanguage`（简体中文/English）；修订模式快捷键 `⌥⌘R` |
| **CLI 与约定** | `Folio/CLI/CommentsCLI.swift`、`CommentConvention.swift` | 新增 `folio comments start / stop` 子命令（默认不写 pid、支持续期、简写块 `~N` 归为文档级、按规范清除）；`CommentConvention` 扩展同时检查 `AGENTS.md`/`CLAUDE.md` 并补充 `start` 说明 |

### 5.2 里程碑拆分与依赖关系

依赖顺序：**R1 → R2 / R3**（R2 的浮层单条拷贝与“查看改动”、R3 的浮层 `Working...` 行与头像簇呼吸动画均依赖 R1 的浮层与头像簇；R1 完成后 R2 与 R3 可并行推进）。

| # | 里程碑 | 交付内容 | 预估工作量（🤖） | 验收（🧑） |
|---|---|---|---|---|
| **R1** | 修订模式核心 UI | 应用级全局开关（`⌥⌘R`）、关闭态全干净与新建自动开启、划选弹“评论”气泡（D7）、文字上层多行圆角色块、`ResizeObserver` 重算、跨块（` … `）与图片/代码块锚定、`endLine` 归一化、右侧边距头像簇（D8）、原生 `NSPopover` 浮层与滚动自动收起 | 3–4 天 | 30 分钟：明暗外观、代码块高亮、跨块划选与 `⌘C`/三击体验、中文输入法、滚动收起手感 |
| **R2** | 一键拷贝与验收闭环 | `CommentPrompt`（绝对路径 + `AGENTS.md`/`CLAUDE.md` 检测 + 中/英双语 + 简写块/超 10 条/自动保存）、`LocalSnapshots` 防合并基线快照、浮层“查看改动”直达基线 diff、`done` 亮圆点、单次写盘批量确认 | 1–1.5 天 | 15 分钟：用真实文档（含 worktree）走一轮 Claude Code / Codex 闭环 |
| **R3** | Working 状态感知 | 侧车单条目单文件协议 + `CommentActivity`（symlink 哈希 / 可选 PID 探活 / 非本人回复自动消解 / 超时）+ `folio comments start/stop` + 浮层/头像簇呼吸动画 + 路径行轻提示 | 1–1.5 天 | 15 分钟：实测运行中、完成、显式 PID 强杀三种场景 |

合计：🤖 约 5–7 天。

---

## 6. 设计决策记录（D1–D8 均已由 🧑 拍板）

| 编号 | 问题 | 最终决定 | 备注 |
|---|---|---|---|
| **D1** | 修订模式开关的作用域与默认快捷键 | **应用级全局记住**（`Prefs.Key.reviewMode`，跨窗口同步），默认快捷键 **`⌥⌘R`** | — |
| **D2** | 关闭修订模式时页内已有评论的视觉表现 | **完全不显示色块和气泡**（纯阅读态） | 评论仍在文件中，右侧栏照常可见；有未读回复或 `done` 待确认时标题栏评论图标带小圆点；关闭态新建评论自动开启修订模式 |
| **D3** | 原地评论卡片承载方式 | **原生 SwiftUI `NSPopover`** | 输入法稳、毛玻璃质感、点击空白及页面滚动自动收起 |
| **D4** | 一键拷贝的快捷键与 Prompt 模板语种 | 快捷键**先待定**；模板默认**简体中文**，设置内预置**简体中文 + English** 可切换 | 解除“Folio 功能必须全部支持快捷键”的约束，快捷键覆盖范围后续统一评估 |
| **D5** | Working 感知是否包含 Claude Code / Codex Hook 配置 | 一期**先不带 Hook 配置**，只做侧车协议 + `folio comments start/stop` CLI | Hook 一键配置记为后续待评估项；一期 Working 为 best-effort CLI 触发 |
| **D6** | 修订模式下的“框选”范围 | **跨块文本划选 + 图片/代码块整块锚定** | 硬性要求：页内框选区域精准 + 文件内单行 `>` 引文让 Agent 清晰读懂评论归属选区 |
| **D7** | 修订模式下划选文本后如何触发评论框 | **选区旁弹出不抢焦点的单按钮“评论”气泡**，点一下再开输入框 | 不劫持焦点，`⌘C` 与双/三击阅读保持原生；未采用“拖拽松手直接弹框 + 空输入框转发 ⌘C” |
| **D8** | 参与者头像簇的页内停靠位置 | **默认停靠正文右侧边距**、对齐选区首行，仅窗口过窄时退化到文本右边界内侧 | 不压正文，延续 `.kani-bubble` 纵向避让；未采用“贴合选区首行右上角” |
