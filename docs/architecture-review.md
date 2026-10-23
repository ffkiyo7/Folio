# Folio 架构评估与未完成功能

评估基于 `main` @ `f4c8ec6`（2026-10-23）。规格以 [README](../README.md) 为准。

结论：里程碑 1–4 已完成；**里程碑 5 完全没开始**；里程碑 6 只完成一部分，**签名与发布还没做**。架构对现在的功能是合适的，但做里程碑 5 之前，有三处需要先整理：`ReaderModel` 太大、`renderer.js` 是单文件、Swift⇄JS 协议没有类型。

> 更新（2026-10-23）：§2.3 第 1–7 条、§3.3 和 §4 第 1–4 步已经处理，各条下面标了 ✅ 和改动说明；没处理的也写明了原因。
>
> 再次更新（2026-10-23）：里程碑 5、6 也已完成，见 §3.1、§3.2（标了 ✅）；同时做了 [feature-plan.md](feature-plan.md) 里的分屏、快捷键设置、自动拷贝和启动选项。还没做的：对照设计稿逐屏检查（浅色、深色），以及第一次真正跑 `tools/package.sh`（会用到钥匙串里的签名私钥）。

## 1. 现状一览

| 里程碑 | 状态 | 说明 |
|---|---|---|
| 1 阅读窗口 | ✅ | Markdown / 代码 / 日志 / 纯文本渲染，实时重载保持位置，路径菜单，各种文件状态 |
| 2 侧栏 | ✅ | 大纲、同文件夹文件、筛选、分隔条、折叠、右键菜单、拖出 |
| 3 查找 | ✅ | ⌘F、⌘P（含 `file#heading`）、⇧⌘F |
| 4 打开方式 | ✅ | 欢迎窗口、设置、默认应用、会话恢复、全局快捷键面板、`folio` 命令 |
| 5 阅读增强 | ✅（原为 ❌ 未开始） | 时间线、并排对比、批注、frontmatter 日期行，见 §3.1 |
| 6 性能 / 富文本 / 发布 | ✅（原为 🟡 部分） | 见 §3.2；发布只到"本机证书签名 + zip"，打包脚本还没实际跑过 |

规模：Swift 约 4,700 行（不含测试），`renderer.js` 866 行，`style.css` 263 行，测试约 830 行。没有第三方 Swift 包；web 依赖由 esbuild 打成 `Folio/Web/vendor/vendor.js` 后提交进仓库。

## 2. 架构

### 2.1 结构

```
AppDelegate / FolioCommands            启动、菜单、退出时保存会话
  └─ WindowManager                     打开请求的路由：同一文件只开一个窗口，文件夹总是开新窗口
       └─ ReaderWindowController
            └─ ReaderModel  (@Observable，每个窗口一个)
                 ├─ FolderModel         只列出文件夹的直接子文件 + FSEvents
                 ├─ FileWatcher         DispatchSource；原子保存后按路径重新打开
                 ├─ TextLoader          BOM → UTF-8 → GB18030 → Latin-1；前 8 KB 有 NUL 就判为二进制
                 ├─ DocumentSearch / QuickOpen / FolderSearch
                 └─ WebBridge ⇄ renderer.js   (WKWebView，WebViewPool 预热一个)
Store (SQLite)       最近打开、会话
Prefs (UserDefaults) 设置
```

数据流：磁盘变化 → `FileWatcher` → `ReaderModel.load`（后台 task，用 `loadGeneration` 丢掉过期结果）→ `apply` → `WebBridge.render(payload)` → `renderer.js` 渲染，再把大纲、当前标题、阅读位置传回 Swift。

### 2.2 做得好的地方

- 依赖很少：系统 SQLite，Carbon 热键，web 依赖离线打包。构建不需要 node。
- 所有文件类型都由一个 WKWebView 渲染，加上预热池，冷启动路径很短。
- 并发清楚：默认 MainActor 隔离，IO 放到 detached task 里，用代数（generation）丢弃过期结果。
- 文件监听考虑了编辑器和 agent 的原子保存（按 0.05 → 1 s 重试），文件被删后又出现会自动恢复。
- 阅读位置统一用"源码行号 + 偏移"表示，重载保位、会话恢复、"拷贝为 Markdown"共用这一套。
- 测试按 AGENTS.md 精简过：unit 覆盖编码、类型、监听、搜索；e2e 只跑主流程。

### 2.3 风险与建议（按优先级排序）

1. **`ReaderModel` 正在变成上帝对象**（[ReaderModel.swift](../Folio/Reader/ReaderModel.swift)，497 行），它同时管文件状态、文件夹、提示条、拷贝、查找、链接、拖放和透明度。时间线、对比、批注要是直接加进来，它会再翻一倍。建议在做里程碑 5 之前，先抽出 `DocumentState`（负责加载、监听、编码），新功能做成独立的控制器挂在 model 上，`DocumentSearch` 现在就是这样做的。
   - ✅ 已完成：加载、监听、编码和重载移进了 [DocumentState.swift](../Folio/Document/DocumentState.swift)，它用 `Change`（text / appended / stale / cleared）通知 `ReaderModel`，由 `ReaderModel` 决定怎么显示。`ReaderModel` 只剩窗口、渲染、提示条和各个功能入口（414 行）。
2. **`renderer.js` 是一个 IIFE 单文件**（[renderer.js](../Folio/Web/renderer.js)）。里程碑 5 要加 diff 渲染、批注图层和对比视图。建议拆成 ES modules，用 `tools/web` 里现成的 esbuild 打包，产物照样提交。
   - ✅ 已完成：源码在 `tools/web/src/`（render、markdown、lines、search、outline、follow、selection、input、style、bridge、state），`npm run build:renderer` 打包成 `Folio/Web/renderer.js`（不压缩，便于调试）。`window.Folio` 的接口没有变。
3. **Swift⇄JS 协议靠字符串约定**：调用是 `"Folio.render(p)"` 这样的字符串，消息用 `type: "outline"` 区分，payload 是 `[String: Any]`。功能一多，两边很容易对不上。建议在 Swift 侧用 `Decodable` 的消息枚举，再把 `window.Folio` 的 API 列成一张表。
   - ✅ 已完成：[PageProtocol.swift](../Folio/Reader/PageProtocol.swift) 里有 `PageMessage`（Decodable）、`PageCall`（所有调用）、`RenderPayload` 和 `PageStyle`；JS 侧在 `bridge.js` 列出消息、在 `main.js` 列出 API。
4. **Markdown 的安全性**：开了 `html: true`，sanitizer 用的是黑名单；web view 对 `/` 有读权限；也没有 CSP。本地文件被注入脚本的风险不高，但并非为零（agent 写出来的文件、下载来的 README 都可能有问题）。建议在 `index.html` 加上 CSP `script-src 'self'` 作为第二道防线，现有渲染不受影响。远程图片目前会加载，涉及隐私（追踪像素），见 §5。
   - ✅ 已完成：CSP 只允许应用自带的脚本（原来的内联错误上报脚本挪到了 `errors.js`）；样式可以内联（KaTeX 需要），图片和媒体按 §5.2 仍可以从任何地方加载。e2e 测试里加了一条：绕过 sanitizer 注入的内联脚本和 `onerror` 都不会执行。
5. **大文件性能和 README 写的不一样**：
   - README 写的是"超过约 1 MB 或者是日志就走虚拟列表"，代码实际是**超过 5000 行**才虚拟化（`VIRTUAL_MIN_LINES`），Markdown 从不虚拟化。
   - 日志追加时，`append()` 对**全部行**重新跑一遍 `logRows()`，`layout()` 又遍历全部行找最长的一行，所以每次追加都是 O(n)。10 MB 的日志持续写入时会卡。
   - Swift 侧每次变化都把整个文件读进来，再用 `starts(with:)` 比较。`lastData`、`lastText` 加上 JS 里的副本，内存大约是文件大小的 3–4 倍。
   - `FolderModel` 的 FSEvents 监听是递归的：在仓库根目录打开时，任何子目录有写入（构建产物、`node_modules`）都会触发刷新。可以过滤成只看直接子项。
   - ✅ 已完成：
     - 日志变长时，Swift 只读新增的字节（先核对之前最后 1 KB 没变，变了就整份重读），JS 只格式化新增的行，最长行也改成增量更新。
     - 文件改成直接读入、不再内存映射：原来映射着正在被改写的文件，文件被截断时可能崩溃，也可能读到已经变了的内容而漏掉刷新。不再保留整份 `Data`，只留文本和最后 1 KB。
     - FSEvents 现在只对直接子项、文件夹本身或它的上级目录的变化刷新（用 `realpath` 对比，忽略大小写）。
     - README 里大文件的说法已经改成和代码一致。Markdown 仍然不虚拟化，没有动。
6. **Store**（[Store.swift](../Folio/Shared/Store.swift)）：SQLite 在主线程上同步执行；`transaction` 失败时不回滚；schema 只有 v1。做批注之前要加 v2 迁移和错误处理。
   - ✅ 已完成：事务里任何一条语句失败都会回滚，`transaction` 返回是否提交成功；所有失败在 DEBUG 下打印 SQLite 的错误信息。schema 没动（v2 留给批注）；SQLite 仍然在主线程上执行。
7. 小问题：
   - 最小化的窗口不会存进会话：`Session.current()` 用 `isVisible` 过滤，最小化窗口的 `isVisible` 为 false。✅ 已修复：最小化的窗口也会保存，恢复时作为普通窗口打开。
   - 没有扩展名的文件一律算作可打开，可执行文件也会出现在侧栏里（打开后显示"不是文本文件"）。✅ 已修复：侧栏对没有扩展名的文件读前 1 KB，有 NUL 字节就不列出，结果按修改时间缓存。⌘P 的递归索引没有做这个检查（git 仓库里一般不会提交可执行文件）。
   - `folio` 命令装在 `/usr/local/bin`，需要管理员密码；Apple Silicon 上这个目录默认不存在。（保持原样，暂不处理）
   - 设置默认应用时通过 dlsym 调用已弃用的 `LSSetDefaultRoleHandlerForContentType`。有 NSWorkspace 兜底，但将来的系统版本可能让它失效。（保持原样，暂不处理）

## 3. 未完成功能

### 3.1 里程碑 5：✅ 已完成（评估时全部未开始）

完成情况（下表是评估时写的缺口）：

- ✅ frontmatter 日期行：依次取 `updated`、`lastmod`、`date`，都没有就用文件修改时间（[DocumentDate.swift](../Folio/Document/DocumentDate.swift)），只在渲染的 Markdown 上方显示。
- ✅ 时间线：`History/` 模块。git 跟踪的文件用 `git log --follow --numstat` 和 `git show`（跟随改名，有未提交的修改时第一项是"未提交的修改"）；否则用本地快照（内容寻址文件 + SQLite 表，策略见 §5.2，另外 60 秒内的连续改动合并成一个、跳过 2 MB 以上的文件和日志）。Swift 侧 Myers 行级 diff（[LineDiff.swift](../Folio/History/LineDiff.swift)，改动太多时退化成整体替换），JS（`diff.js`）只画合并/并排两种视图。右侧玻璃面板、+/− 计数、来源标签。
- ✅ 并排对比：两个窗格（分屏），按行对齐、同步滚动，"标出差异"开关和"N 处不同"计数。入口是侧栏右键"与当前文件对比"、⋯ 菜单和"文件"菜单的"与…对比…"（用 ⌘P 的面板挑文件；§5.2 写的是"前往"菜单，最后放在了"文件"菜单，和"在分屏中打开…"在一起）。
- ✅ 批注：Store v2 的 `annotations` 表；每条存原文、前后各 32 个字符和源码行号，重新渲染时按上下文匹配、同分取离行号最近的（`anchor.js`，有 node 测试）；找不到就标为失效，列在批注面板的"N 条批注找不到原文"里，可以拷贝或删除。CSS Custom Highlight API 画高亮，不改文档的 DOM。笔记没有按设计稿贴在对应行旁边，而是右侧面板里的卡片列表（按文中顺序编号），见 README 的 Design decisions。

| 功能 | README 规格 | 还缺什么 |
|---|---|---|
| 文件时间线 ⌥⌘T | git 跟踪的文件用 `git log --follow` / `git show`，否则用本地快照；以 diff 显示，有合并/并排切换、+/− 计数和来源标签 | `History/` 模块；快照策略（什么时候拍、保留多久、占用上限）；diff 引擎（建议 Swift 侧算行级 diff，JS 只负责渲染）；右侧玻璃面板 |
| 并排对比 | 两个文件对齐，改动、新增、删除分别着色，缺失的一侧画斜线，"标出差异"开关 | 入口没定义（怎么选第二个文件）；和时间线共用 diff 引擎 |
| 私人批注 | 选中文字后弹出浮条（4 种颜色、添加笔记、拷贝），笔记显示在右边距，标题栏有按钮可以隐藏；存在数据目录里 | Store v2 的表；锚定方案（文件被 agent 改写后怎么重新定位）；渲染层叠加；标题栏按钮 |
| frontmatter 日期行 | 隐藏 frontmatter，只在文档上方显示一行"更新于 …" | frontmatter 已经隐藏了（`md.use(frontMatter, () => {})`），日期行还没做；日期取哪个字段还没定 |

### 3.2 里程碑 6：部分完成

| 项 | 状态 |
|---|---|
| 10 MB 文件性能 | ✅（原为 🟡：行视图已经虚拟化；日志追加是 O(n)，Markdown 不虚拟化，也没有性能基准）。日志追加在 §2.3 第 5 条已改成增量。实测（Apple Silicon，从建窗口到看到内容）：10 MB 日志（10.4 万行）约 0.1 秒，之后每次追加约 0.1 秒；10 MB 格式化的 JSON 约 0.15 秒；5 MB 压成一行的 JSON 约 0.4–0.75 秒；4 MB、4 万个标题的 Markdown 2–4 秒（JS 渲染约 2 秒，Markdown 不虚拟化），改动后重新渲染 2.5–6 秒。README 承诺的日志和 JSON 都满足，所以没有改代码；测量用的是临时测试，量完删了（AGENTS.md 不让为这个加 e2e） |
| 富文本拷贝 | ✅（原为 🟡：选区的 ⌘C 用 WebKit 默认行为；"拷贝全文为富文本"只取 `innerHTML`，没有内联样式，代码颜色会丢，KaTeX 公式会重复）。现在 Markdown 的 ⌘C 和"拷贝全文为富文本"都走 `copy.js`：样式内联（浅色语法配色、代码块、表格、引用、行内代码、链接），公式只留一份 `$TeX$`，任务框变成 ☑/☐，去掉拷贝按钮和"更新于"行；纯文本也从同一份结果取，公式不会重复 |
| 签名与发布 | ✅（原为 ❌：ad-hoc 签名，没有 Team ID 和打包脚本）。Release 用本机的 Apple Development 证书签名（团队 DY725KK25V），Debug 仍是 ad-hoc，测试不碰钥匙串；`tools/package.sh` 构建 Release 并打成 zip。**脚本和 Release 构建都还没跑过**：第一次用签名私钥时钥匙串可能要密码。版本号仍是 0.1 |

### 3.3 README 与代码对不上的地方

- README 的 Layout 里列了 `History/` 和 `Annotations/` 目录，这两个目录还不存在（属于里程碑 5）。✅ 现在都有了。
- ✅ README 里"Developer ID signed and notarized"那句已改成本机证书签名、不公证、用 `tools/package.sh` 打包。
- 大文件的阈值，见 §2.3 第 5 条。✅ README 已改成和代码一致。

## 4. 下一步（按 §5 的决定排好的顺序）

1. ✅ 为里程碑 5 铺路的重构：拆分 `ReaderModel`，`renderer.js` 改成模块，桥接协议加上类型。
2. ✅ 在 `index.html` 加 CSP。
3. ✅ 日志追加改成增量更新，FSEvents 只看直接子项。
4. ✅ ⌘P / ⇧⌘F 扩展到子文件夹：新增 [FileIndex.swift](../Folio/Folder/FileIndex.swift)。git 仓库里用 `git ls-files --cached --others --exclude-standard`，否则遍历目录，跳过隐藏目录和 `node_modules`、`build`、`DerivedData` 等目录；从家目录或更上层开始遍历时，跳过"文稿""下载""图片"等会触发隐私弹窗的文件夹。最多 5,000 个文件，结果显示相对路径。窗口新增了 `root`，也就是打开窗口时的那个文件夹：用 ⌘P 跳进子文件夹后，侧栏显示那个子文件夹，⌘P 和 ⇧⌘F 仍然搜索 `root`。会话恢复时也会保存 `root`。另外，⇧⌘F 输入新内容时，正在进行的旧搜索现在会真正取消（原来后台搜索会一直跑完）。
5. ✅ 里程碑 5：frontmatter 日期行 → 时间线（同时做出 diff 引擎）→ 并排对比 → 批注。
6. ✅ 签名改为本机的 Apple Development 证书，加一个打包脚本（还没实际跑过）。

## 5. 决定

### 5.1 已确认（2026-10-23）

| 问题 | 决定 | 对实现的影响 |
|---|---|---|
| 里程碑 5 先做哪个 | **时间线优先** | 顺序：日期行（小，顺手做）→ 时间线 → 并排对比（复用 diff 引擎）→ 批注 |
| 文件被改写后批注怎么办 | **按原文重新定位，找不到就标为失效** | 每条批注存原文、前后各约 32 个字符的上下文和源码行号。重新渲染时先在行号附近找原文，再全文找；都找不到就标为"失效"，留在批注列表里由用户删除。需要一个能列出失效批注的地方（侧栏或面板） |
| ⌘P / ⇧⌘F 的范围 | **包括子文件夹**，侧栏保持平铺 | 需要一个递归的文件索引：在 git 仓库里用 `git ls-files --cached --others --exclude-standard`（自动遵守 .gitignore），不在仓库里就用 FileManager 枚举，跳过隐藏目录和 `node_modules` 等，并设文件数上限。结果行要显示相对路径 |
| 发布方式 | **只有免费账号和本机 Xcode 证书，没有公证** | 做不了 Developer ID 签名和公证，也就谈不上 Sparkle 自动更新。里程碑 6 的发布部分缩小为：用 Apple Development 证书签名（每次构建的签名身份不变，Launch Services 的默认应用设置不会因为重新构建而失效），再加一个打包成 zip 的脚本。给别人用时，对方要在"系统设置 › 隐私与安全性"里手动放行。README 里"Developer ID signed and notarized"那句需要改 |

### 5.2 没有单独问、按默认处理的（有异议再改）

| 问题 | 默认做法 |
|---|---|
| Markdown 里的远程图片 | 继续加载（README 里的徽章、截图很常见）；CSP 只限制脚本 |
| "更新于 …"的日期从哪来 | 依次取 frontmatter 的 `updated`、`lastmod`、`date`，都没有就用文件的修改时间 |
| 并排对比的入口 | 侧栏文件右键加"与当前文件对比"；"前往"菜单加"与…对比"（用 ⌘P 那套面板挑文件） |
| 本地快照策略 | 只给打开过的文件拍快照，在看到文件变化时拍；每个文件保留最近 50 个或 30 天，总量上限 500 MB，超出时先删最旧的 |
| diff 在哪一侧算 | Swift 侧算行级 diff（Myers），JS 只负责渲染 |
