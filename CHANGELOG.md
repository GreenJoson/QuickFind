# 更新日志 / Changelog

[简体中文使用说明](./README.zh-CN.md) · [English guide](./README.md) · [MIT](./LICENSE)

## 本次更新概览 / Release highlights

从 v2.2.9 升级至 v2.2.23 的主要变化

- **新增**　搜索结果可直接拖到其他应用、支持自定义全局快捷键、全局划词/双击翻译浮窗（支持所有网站与任意桌面软件）、输入框中译英、优先免费翻译和最近截图管理。
- **改进**　划词翻译浮窗自动调整大小和位置。加快文件名搜索和结果排序。文件索引增量保存，重建时可继续搜索。区域截图先定格再框选。翻译设置的帮助文字移到对应选项下方。
- **修复**　修复安装在 `/Applications/<子文件夹>/*.app`（如 Adobe Photoshop 2026）的 root 权限应用无法弹出管理员授权卸载的问题；修复英文文章夹杂少量汉字时被误判为中文并原样返回英文的问题；解决部分编辑器按一次快捷键只选中原文、空格触发漏判及临时目录旧路径残留等问题。
- **升级提示**　原有连按空格开关状态会保留。触发次数由 3 次改为至少 4 次，快速多按只翻译一次。首次使用时可在「偏好设置 → 翻译」开启。
- **已知限制**　文件变更通知受 macOS 调度影响，系统繁忙时新文件可能延迟数秒出现在结果中。

This update adds dragging search results into other apps, custom hotkeys, an automatically sized translation popup for browser selections, in-place Chinese-to-English replacement, free-engine priority and screenshot history controls. Filename searches and sorting are faster. Index updates use incremental saves. The repeated-space setting is preserved on upgrade and requires four or more taps.

---

## [v2.2.23] - 2026-12-26

- **搜索结果可直接拖出**　按住搜索结果或「最近打开」中的任意一行，即可把文件拖到聊天软件、邮件、浏览器上传框或 Finder。只复制不移动，原文件始终留在原位；拖拽途中用 `⌘ + Tab` 切换到其他软件也不会中断。文件已被删除时不启动拖拽并给出提示。
- **点选不再跳动**　鼠标单击结果时立即选中，列表不再自动滚动居中（键盘上下键仍会滚动到可见位置）。
- **连按空格转英文更可靠、更快**　修复拼音输入法用第一下空格上屏候选词后，按满 4 下仍没有反应的问题。连按结束后的等待从 0.45 秒缩短到 0.2 秒，稍慢补按的空格会并入同一轮。触控板惯性滚动不再中断输入翻译。
- **DeepSeek 更新到 `deepseek-flash`**　官方直连接口的旧模型名 `deepseek-chat` / `deepseek-reasoner` 自动换成最新名称，并关闭默认开启的思考模式以加快返回。关闭「免费翻译优先」后，输入翻译和划词翻译会真正优先使用已填 Key 的 AI，失败或超过 3 秒时改用免费译文。
- **Drag results out**　Drag any search result or recent item into chat apps, mail, browser upload areas or Finder. Files are copied, never moved, and the drag survives switching apps with `⌘ + Tab`. Missing files show a notice instead of starting a drag.
- **More reliable repeated-space translation**　Fixed missed triggers when a Chinese input method uses the first Space to commit a candidate. The wait after the last tap drops from 0.45s to 0.2s, slower extra taps join the same run, and trackpad momentum no longer cancels the translation.
- **DeepSeek now uses `deepseek-flash`**　Retired names on the official endpoint are updated automatically and thinking mode is turned off for faster replies. Turning off "free engines first" now makes input and selection translation prefer your configured AI, falling back to free results on failure or after 3 seconds.
- **Steadier clicks**　Clicking a result selects it immediately without re-centering the list. Arrow-key navigation still scrolls.

## [v2.2.22] - 2026-12-22

- **全局划词翻译（支持所有网页与任意桌面软件）**　移除原先仅限 11 个浏览器的白名单限制，升级为真正的**全局划词/双击翻译**——可在任意浏览器（Chrome、Safari、Arc、Edge、Firefox、Ego 等）的所有网站，以及任意桌面软件（T3 Code、VS Code、微信、Slack、Notion、PDF 预览、备忘录、邮件等）中拖选或双击文字直接弹出译文；
  - **修复普通网页取词失败的问题**：不再因页面搜索框/地址栏持有焦点而中断划词，AX 父节点遍历深度从 32 层提升至 96 层，同时检查拖动终点/起点与焦点节点，并在无障碍接口不暴露选区的页面或 Electron/PDF/聊天软件中自动启用**无损临时剪贴板 `⌘C` 兜底**（读完即刻完整恢复原剪贴板内容，绝不污染且跳过密码框与文件复制）；
  - **防误触保护**：自动排除窗口拖拽/缩放、滚动条、滑块、按钮、分隔条与 Finder 文件列表，避免正常操作时误弹翻译浮窗；设置页文案同步更新为「全局划词翻译」。
- **Global selection translation**　Removed the hardcoded 11-browser whitelist so drag/double-click selection translation now works globally across all websites and macOS apps (browsers, Electron apps, PDF viewers, editors, and messaging apps). Increased AX ancestor walk depth from 32 to 96, removed the focused-input abort, checked both drag end and start points, and added a safe non-destructive temporary-clipboard `⌘C` fallback (restoring original pasteboard items immediately and skipping secure fields, file URLs, window moves/resizes, and UI chrome controls).

## [v2.2.21] - 2026-12-21

- **软件连根卸载**　提权卸载白名单与辅助进程支持 `/Applications/<子文件夹>/*.app`（如 Adobe Photoshop 2026），与扫描层级保持一致（仍排除 `Utilities`、嵌套 `.app` 和更深目录）。逐级使用 `O_DIRECTORY | O_NOFOLLOW` 和 `(st_dev, st_ino)` 校验，保持防软链与防 TOCTOU 安全；不在自动提权范围内的权限错误给出更明确的操作提示。
- **App uninstaller**　Privileged uninstall now supports one-level subfolder apps under `/Applications/<folder>/*.app` (such as Adobe Photoshop 2026), matching app discovery while continuing to exclude `Utilities`, nested `.app` bundles, and deeper paths. Both directory levels and the target bundle are verified via `O_DIRECTORY | O_NOFOLLOW` and `(st_dev, st_ino)` to remain symlink- and TOCTOU-safe. Permission errors outside the allowlist now show clearer guidance.

## [v2.2.20] - 2026-12-21

- **翻译语言识别**　自动翻译改按汉字数与英文词数判断主语言，英文文章夹杂少量汉字（如引用中文词语）时不再误判为中文而原样返回英文，同时保留中文夹带英文术语或文件名时的中译英判断。Google 自动翻译若检测到源语言与目标语言相同，会自动翻转目标语言（`en` ↔ `zh-CN`）重试一次。输入框原地翻译触发逻辑不变。
- **Translation language detection**　Auto translation now compares CJK character count against Latin word count so English text quoting a few Chinese characters still translates into Chinese, while Chinese text containing English identifiers or filenames still translates into English. When Google auto mode detects the same language as the requested target, QuickFind retries once with the flipped target (`en` ↔ `zh-CN`). In-place input translation triggering is unchanged.

## [v2.2.19] - 2026-12-19

- **划词翻译**　浮窗根据译文换行和当前屏幕的可用空间调整宽高。短句保持紧凑，长文优先完整显示，超长内容可滚动阅读。靠近屏幕边缘时，浮窗会自动调整位置，尽量避开鼠标。
- **Selection translation**　The popup adapts to line wrapping and available screen space. Short translations stay compact, while longer ones expand before scrolling is needed. The popup stays on the current display and moves away from the pointer when space allows.

## [v2.2.18] - 2026-12-18

- **文件搜索**　加快英文和常用汉字的文件名搜索，减少候选结果排序时的重复计算。保留原有评分、应用别名、高亮和文件存在性检查，无需重建索引。
- **File search**　Faster filename searches for ASCII and common Chinese characters, with less work during sorting. Ranking, app aliases, highlighting and live file checks are preserved. No index rebuild is required.

## [v2.2.17] - 2026-12-18

### 偏好设置 / Preferences

- 精简翻译偏好设置，将操作说明放到对应选项下方，统一字号和左对齐。

## [v2.2.16] - 2026-12-18

- 修复部分编辑器更新选区较慢时，按一次 `⌥↩` 只会全选的问题。写回前等待原输入框确认选区。
- 空格翻译改为快速连按 4 次及以上，停下后只翻译一次。保留原开关状态，兼容松键事件缺失和系统双空格自动句号。

## [v2.2.15] - 2026-12-18

- 输入翻译改为原地替换，不显示浮窗。修复某些编辑器只选中原文却误报成功的问题。写回后核对实际内容，必要时向原输入框粘贴一次。网页划词翻译仍显示浮窗。

## [v2.2.14] - 2026-12-18

- 新增可选的三次空格输入翻译。该版本在普通输入框中检测到三个实际空格和中文后发起翻译，成功写回英文时一并移除触发空格，不模拟发送。保留原有输入翻译快捷键。v2.2.16 起改为至少 4 次。

## [v2.2.13] - 2026-12-18

- 统一截图工作室底部清空剪贴板、复制、另存为和保存四个按钮的高度、宽度、字号和图标间距。

## [v2.2.12] - 2026-12-18

- 浏览器划词翻译可在鼠标旁显示译文，支持复制和朗读。输入翻译默认使用 ⌥↩，只在原输入框与选区保持不变时尝试写回英文，不自动发送。
- 「最近截图」可单张移除或一键清空。顶部垃圾桶仍只清空标注，底部单独提供清空系统剪贴板的操作。

## [v2.2.11] - 2026-12-18

- 文件搜索、直接翻译、局部截图、全屏截图和桌面录屏支持自定义全局快捷键。冲突时保留原组合，侧栏和菜单跟随设置更新。
- 翻译新增按需调用 AI API 开关。免费引擎和本地模型都没有结果时，才依次尝试需要密钥的厂商。
- 即时截图去除固定等待。局部截图优先定格鼠标所在屏幕，选区跨桌面置顶，裁剪失败时不再重截变化后的画面。

## [v2.2.10] - 2026-12-13

### 性能优化
- 默认每 6 小时做一次全量校验，保留用户已选的间隔。实时监听继续处理文件变化，重建时可搜索上一份完整索引。
- 小批量变更单独保存，减少完整索引重写。修正临时目录中文件改名或删除后旧路径残留的问题。
- 减少索引中的重复字符串和扫描期间的锁等待。隐藏搜索窗口时暂停自动重搜，显示时补上待处理的刷新。
- 加速普通关键词、中文和通配符查询，只对展示的索引结果计算高亮。

---

## [v2.2.9] - 2026-12-09

### 修复 / Fixed
- **修复原生红黄绿窗口按钮悬浮在主窗口上方的问题**：在 `MainWorkspaceView` 根视图添加 `.ignoresSafeArea()`，使主界面延伸至 `.fullSizeContentView` 顶部，让 macOS 原生红黄绿按钮精准嵌入 38pt 标题栏内并垂直居中对齐。

---

## [v2.2.8] - 2026-12-09

### 修复与体验优化 / Fixed & Improved
- **恢复 macOS 原生红黄绿窗口按钮，彻底支持原生全屏、悬停分屏与双屏最大化切换**：
  - 移除自绘假圆点按钮，改用 macOS 原生 `standardWindowButton`（搭配 `.unifiedCompact` 透明标题栏垂直居中对齐，与 T3 Code / Finder 完全一致）：点击绿灯直接进入原生全屏、悬停绿灯支持系统原生的「进入全屏幕 / 填充 / 拼贴左侧 / 右侧 / 移到另一显示器」菜单，红灯仍安全收起到状态栏不退出，黄灯最小化到程序坞；
  - 修复双显示器副屏上因 `constrainFrameRect` 菜单栏高度差导致双击标题栏最大化后无法识别或切换还原的问题；
- **看图预览新增显式「缩小 / 放大」按钮与 `⌘+` / `⌘-` / `⌘0` 快捷键**：工具栏提供一键放大、缩小与适应窗口按钮，并支持键盘快捷键与 `⌘ + 滚轮` / 触控板双指缩放。

---

## [v2.2.7] - 2026-12-09

### 进一步性能与主线程流畅度优化 / Further CPU & Main-Thread Optimization
- **消除索引期主线程卡顿与 GCD 线程堆积**：
  - `FileIndex.entry(for:)` 严格限定为 O(1) 哈希查找，杜绝扫描期在主线程对百万级条目执行 O(N) 线性遍历；
  - 扫描工作池改用固定 3+2 共享游标消费模式，不再为每个子目录创建大量阻塞在信号量上的 GCD 线程；
  - 跳过扫描中间进度刷新时的百万级 `indexByPath` 临时字典构建；
  - 默认排除 `Library/pnpm` 与 `Library/Python` 包管理缓存目录，减少数十万无效缓存文件扫描。

---

## [v2.2.6] - 2026-12-09

### 深度 CPU 与内存性能优化 / CPU & Memory Overhaul
- **彻底解决索引期及后台常驻 CPU 飙升至 150%–280%、内存峰值 3.6GB 与反复重扫的问题**：
  - **斩断 FSEvents 死循环重扫**：在 `FileIndex.handleFSEvents` 中优先过滤已排除目录（`Library/Caches` / `DerivedData` / `.build` / `node_modules` 等），不再因 `MustScanSubDirs` 触发全盘重扫（改为仅针对非排除目录做有界局部补扫），并对全局重扫加入 30 秒冷却保护；
  - **低功耗能效核后台扫描**：扫描并发从 8 条高优 `.userInitiated` 性能核线程调整为 3 条 `.background` 低优后台线程（TCC 目录限流为 2 条），大幅降低扫描期 CPU 占用与发热量；
  - **预编译排除规则零堆分配（`CompiledExclusions`）**：消除遍历百万文件时每文件重复拼接路径产生的数千万次堆内存分配；
  - **O(1) 交换删除与免整表拷贝**：FSEvents 单文件删除由原先 O(N) 重建 50 万项字典改为 O(1) 尾元素交换，并移除每次事件回调对整个 `pathToIndex` 的整表复制；
  - **LaunchServices 别名缓存与作用域收敛**：`localizedAppAlias` 仅对顶层应用程序目录查询并缓存结果，消除 `app.quickfind.fsevents` 线程频繁 XPC 阻塞；
  - **降频节能落盘与单缓冲序列化**：进度快照间隔调整为 2 秒，增量缓存落盘防抖提升至 30 秒（退出时仍同步落盘），且采用单块连续字节缓冲写入 `index_v2.bin`，彻底告别每 1 秒写 60MB 磁盘与 3.6GB 内存峰值。

---

## [v2.2.5] - 2026-12-09

### 修复与体验优化 / Fixed & Improved
- **彻底修复窗口最大化留白、拖拽受限、层级异常与切换页签自动缩回的问题**：
  - **100% 无缝铺满屏幕**：移除最大化时四周 12pt 留白与最大化圆角缝隙，点击绿色按钮或双击标题栏即可完全贴边覆盖当前屏幕可用区域（同时支持 `⌃⌘F` 进入 macOS 原生全屏）；
  - **与常规软件同层级（`.normal`）且自由拖拽缩放无上限**：全页签统一使用 `.normal` 窗口层级与标准 `fullScreenPrimary` 行为（与 T3 Code / Finder 同级），并设置 `NSHostingView.sizingOptions = []` 与无限 `maxSize`，任意拖拽四边都可顺滑缩放，不再被固定尺寸锁死；
  - **切换功能页签不再缩回初始尺寸**：最大化或手动拖拽调整窗口大小后，在「文件搜索 / 即时翻译 / 看图预览 / 截图与标注 / 桌面录屏 / 磁盘清理 / 偏好设置」之间切换时严格保持当前窗口尺寸与最大化状态；最大化状态下切换到其他软件再切回也不会意外自动隐藏。

---

## [v2.2.4] - 2026-12-09

### 体验优化 / Improved
- **看图预览与工作区窗口自动显示在程序坞（Dock）与 `⌘ + Tab` 应用切换器中**：
  - 默认启用「打开窗口时显示」动态模式：打开看图预览、截图标注、桌面录屏、磁盘清理等界面时自动切换为 `.regular` 常规应用模式，立刻出现在底部 Dock 与 `⌘ + Tab` 切换器，切换到其他软件后随时可按 `⌘ + Tab` 或点击 Dock 图标原位切回（保留窗口位置、大小与缩放状态）；关闭窗口收起到顶部状态栏后自动收回 `.accessory` 模式不占 Dock；
  - 在「偏好设置 → 常规 → 系统与性能」新增 **程序坞 (Dock) 与 ⌘Tab 显示** 选项，支持自由切换「打开窗口时显示（推荐） / 始终常驻程序坞 / 仅顶部状态栏隐藏」。

---

## [v2.2.3] - 2026-12-07

### 极致性能优化 / Performance Overhaul
- **缩略图画廊切换「小 / 中 / 大 / 正方形 / 瀑布流 / 列表」彻底告别 2–3 秒卡顿，实现毫秒级瞬切**：
  - **底层全面替换为原生 AppKit `NSCollectionView` + GPU `CALayer` 真复用引擎（`NativeThumbnailCollectionView` / `GalleryCollectionLayout`）**：摒弃 SwiftUI `LazyVGrid` 切换列数时主线程重建并动画差值数百上千个视图的性能瓶颈，无论目录有多少张图片，内存仅常驻并复用当前可见区域的轻量单元，空间分桶索引保证 5,000 张图片单次切档排版 < 5ms；
  - **统一 360px 高清缩略图缓存桶 + 零拷贝直读**：解码一次即可在「小 / 中 / 大 / 瀑布流 / 列表 / 底部条」之间 100% 命中 L1 内存缓存，切换视图尺寸不再重复解码或重新读盘；
  - **消除顶层窗口联动重绘与切档动画卡死**：移除切换按钮的隐式全网格布局动画，并将画廊显示偏好与 `AppSettings` 的 `@Published` 广播解耦，杜绝点击切换时触发整个主工作区重绘与点击丢事件；
  - **切换视图自动保持当前浏览位置锚点**：在小/中/大/正方形/瀑布流/列表间自由切换时，平滑保持当前正在查看的图片在视口内。

---

## [v2.2.2] - 2026-12-07

### 新增功能 / Added
- **缩略图画廊新增「瀑布流」布局模式（正方形 / 瀑布流一键切换）**：
  - 在「小 / 中 / 大」网格模式下新增 **正方形 | 瀑布流** 切换按钮；
  - **瀑布流模式**严格按照每张图片的真实宽高比等比缩放排版（横图呈宽卡片、竖图呈高卡片，不再全部裁成正方形），采用最短列贪心均衡算法，自动随窗口宽度动态分列。

### 修复与性能飞跃 / Fixed & Performance (100×)
- **修复「小」与「中」缩略图比例接近甚至倒挂的问题**：
  - 修正网格卡片固定像素宽度约束（避免 SwiftUI `scaledToFill` 撑宽网格列）并重新拉开三档目标尺寸（小 ~68pt / 中 ~148pt / 大 ~252pt），在任意窗口宽度下严格保证「小 < 中 < 大」阶梯差异清晰直观。
- **百倍级画廊加载与导出保存性能重构（`ImageThumbnailPipeline`）**：
  - **L1 内存 + L2 持久化磁盘缩略图缓存**（`~/Library/Caches/QuickFind/ThumbCache/v1`，按路径 + 修改时间 + 文件大小 + 清晰度分桶自动失效与 256MB 自动清理），二次打开大目录瞬开；
  - **零全页重绘架构（`AsyncThumbnailImageView`）**：单张缩略图解码完成仅局部刷新对应格子，彻底消除大目录滑动时数百次全页 SwiftUI 重绘与重复排序；
  - **可视优先（LIFO）多核并发解码 + 滚动离屏自动取消 + EXIF 嵌入式缩略图极速通道**；
  - **多核并行批量读取元数据**（`DispatchQueue.concurrentPerform`，128 张并发分批读取，比逐张串行快数十倍）；
  - **原图内存缓存 + 相邻图片后台预加载**（`±1/+2` 张），切图几乎零延迟；
  - **导出保存全异步提速**：仅在展开「缩放压缩与导出」面板时才后台估算体积（浏览看图不再白白编码 WebP），并复用已编码缓存数据实现毫秒级保存落盘，所有缩放、编码与原子写入全脱离主线程。

---

## [v2.2.1] - 2026-12-07

### 新增功能 / Added
- **看图预览可展开全区缩略图画廊与详细列表模式**：
  - 底部缩略图条顶部新增「向上展开」拉条按钮（支持点击或向上滑动展开，顶部工具栏也提供一键切换），向下滑动、点击收起或按 `Esc` 即可回到大图预览；
  - **手机端风格平滑弹性滚动**：支持触控板/滚轮弹性惯性滚动、一键「定位当前」以及文件名/格式实时过滤；
  - **小 / 中 / 大三种网格尺寸 + 宽度自适应分列**：根据窗口宽度与侧边栏状态自动计算并分配每行列数，切换大尺寸自动升清缩略图，底层升级为 360 项有界并发 LRU 按需解码缓存；
  - **详细列表模式（列表）**：展示缩略图、文件名、格式（彩色标签）、像素尺寸、文件大小、创建时间与修改时间，支持点击表头或排序菜单按任意字段升降序排列，以及右键查看/定位 Finder/复制路径/移入废纸篓。

---

## [v2.2.0] - 2026-12-05

### 新增功能 / Added
- **应用程序优先搜索与一键启动**：自动索引 `/Applications`、`/System/Applications` 与 `~/Applications`（支持中英文应用名如 `WeChat`/`微信`、`Antigravity`），匹配到的应用程序以「应用」标签自动置顶排序，回车秒开。
- **多厂商 AI 翻译中心**：支持 **Groq（极速低价/免费额度）**、**DeepSeek**、**硅基流动 SiliconFlow**、**通义千问 DashScope**、**智谱清言 GLM**、**Kimi (Moonshot)**、**豆包火山方舟**、**OpenRouter**、**OpenAI**、**Google Gemini**、**Ollama 本地离线模型**与**自定义 OpenAI 兼容中转站**；支持一键填入常用/低价模型与多厂商并发对照翻译。
- **多语言界面支持（主导航与设置核心框架）**：新增 **跟随系统 / 简体中文 / English / 繁體中文 / 日本語** 界面语言切换（在「偏好设置 → 常规」即时切换无需重启，并在 `Info.plist` 声明 `CFBundleLocalizations`；目前已覆盖主侧边栏导航、快捷操作与设置核心页签，后续版本继续补全各子面板细节文案）。
- **AI API Key 迁移至 macOS Keychain**：多厂商 API 凭据加密存储在系统钥匙串，强制远程接口使用 HTTPS（仅本机回环 Ollama 允许 HTTP），杜绝明文落盘与空地址误发凭据。
- **FSEvents 断点增量续扫**：持久化内核事件检查点与条目数校验，重启 QuickFind 时直接从上次事件 ID 增量回放关闭期间的文件变更，彻底告别冷启动重复全量扫描。
- **看图器快捷键、完整右键菜单与批量工具箱**：
  - 看图预览新增 `⌘C` 复制、`⌘V` 粘贴、`Delete`/`Backspace` 移入废纸篓并自动切下一张、交互式框选裁剪、内联重命名与完整原生右键菜单；
  - 新增**批量重命名**：内置常用模板与变量（`{name}`/`{n:03}`/`{date}`/`{time}`/`{w}`/`{h}`/`{parent}`）、查找替换、实时预览与两阶段防碰撞执行；
  - 新增**批量/单图改变尺寸**：内置 `95%`/`75%`/`50%`/`25%`/`20%`/`10%` 百分比快捷档与自定义百分比；自定义像素宽高支持勾选/取消**锁定等宽高比**（如 `500×500` 改宽 `250` 自动变 `250×250`，取消则独立自定义）；
  - 新增**智能最优算法压缩**：自动检测并竞速调用开源编码器（`cwebp -m 6`、`avifenc`、`cjpeg`、`pngquant` + `oxipng`、`FFmpeg 调色板量化 PNG` 与 `Apple HEIC/ImageIO`），按最小体积自动胜出并支持绝不增大已压缩原图。

### 修复与加固 / Fixed & Hardened
- **修复 `root:wheel` 应用无法卸载**：针对通过 `.pkg` / App Store 安装的 root 权限 `.app`，卸载时自动唤起 macOS 原生 Touch ID / 管理员授权并在授权后二次校验 `(st_dev, st_ino)` 防 TOCTOU；同时加固 `~/.Trash` 防符号链接穿越并修正卸载结果提示。
- **修复截图时主窗口自动退到后台**：新默认保持主窗口可见（方便直接截取 QuickFind 自身或任意软件），开关统一收纳在「偏好设置 → 截图与录屏」及截图工作室顶部工具栏，移除侧边栏冗余勾选项。
- **全量修复 Codex 静态代码审核发现的问题**：
  - FSEvents 断点仅在全量扫描及回调提交后推进，退出前停止监听并事务化校验落盘；
  - 批量压缩防 APFS 大小写不敏感同文件误删、跨目录输出防覆盖冲突、严格无损/原格式校验与真取消/子进程超时终止；
  - 看图器删除键防长按连删与异步切图期间误删、裁剪像素边界精确取整、模板单次分词防二次替换。

---

## [v2.1.0] - 2026-12-04

### 新增功能 / Added
- **集成极速看图器**：支持 PNG / JPG / WebP / PSD / HEIC / GIF / SVG / AVIF / JXL / RAW / TIFF / BMP / ICO，打开单张即自动索引同目录全部图片；支持滚轮切图、自动轮播、自定义画布背景色（默认纯黑/棋盘格）、GPU 简易调色、缩放压缩转格式，以及 Windows 风格一键关联系统图片格式。
- **统一 macOS 顶部标题栏与品牌识别**：补全红/黄/绿三色交通灯窗口按钮（关闭收起状态栏、缩小、放大铺满/还原），完整展示 `QuickFind` 品牌与版本号，并新增「关于 QuickFind」设置页。

---

## [v2.0.0] - 2026-12-03

### 新增功能 / Added
- **全新可折叠侧边栏工作台**：整合文件极速搜索、多引擎即时翻译、截图与标注工作室（原生 AppKit 标注画布、定格区域截图、3 秒延时截图、画笔/方框/椭圆/箭头/标题/马赛克/水印）、桌面录屏与 MP4 剪辑压缩、以及磁盘清理（一键缓存清理、软件连根卸载、孤儿残留与大文件雷达）。
- **直达路径解析**：在搜索框直接粘贴任意未索引路径（如 `/private/tmp/...`、`~/...`、`file://`）即可直达查看与补全。
- **完全磁盘访问权限零弹窗守卫**：未授予完全磁盘访问权限时自动跳过受保护沙盒目录，避免反复弹出系统授权窗。
