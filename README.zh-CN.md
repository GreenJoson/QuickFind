# QuickFind

**macOS 版 Everything** —— 基于 100% 纯原生 Swift 构建的毫秒级本地文件搜索、多引擎即时翻译与磁盘/软件连根清理工具。

[English](./README.md) | 简体中文

---

## 核心特性

1. **毫秒级全盘文件秒搜（类似 Windows Everything）**
   - **百万级文件毫秒响应**：底层采用 POSIX `opendir`/`readdir`（直接读取 `d_type` 零 `lstat` 开销）+ 多核广度优先（BFS）扫描，持久化为紧凑二进制缓存 `index_v1.bin`，冷启动秒开。
   - **`FSEvents` 微秒级实时增量同步**：新编译产出的 `.ipa`/`.apk`、下载、改名、删除在 0.2 秒内自动同步，并在渲染前做实盘校验，彻底杜绝“幽灵文件”。
   - **完整匹配语法**：支持子串匹配、通配符（`*.apk`、`img_?.png`）、自动正则（`^README`、`\.swift$`）、排除词（`!node`）、路径匹配（`Projects/ build`）及类型筛选（`dir:` / `ext:md,json`）。
   - **任意路径直达（Go to Path）**：直接粘贴 `/private/tmp/...`、`~/...` 或 `file:///...` 路径（即使不在索引目录内也能直接打开、浏览目录内容、按 `Tab` 逐级补全；若临时文件已被清理则自动定位到最近存在的上级目录）。

2. **一步直达多引擎长文翻译（`⌥ + T`）**
   - 全局按 `⌥ + T`（或设置切换为 `左 ⌥ × 2`）一步直接呼出**自适应多行可滚动文本框**，支持整篇多段落长文自动换行与滚动。
   - 并发请求 **DeepSeek AI + Google 翻译 + 有道词典 + MyMemory + macOS 系统离线词典**，支持语音朗读与 `↵` / `⌘1~5` 快捷复制。

3. **磁盘缓存扫描 & 软件连根卸载（`⌘ + D`）**
   - **专项安全清缓存**：覆盖 AI 编程工具、Xcode `DerivedData`、Flutter/Dart、Gradle、npm/pnpm、剪映/CapCut、微信/飞书/Telegram/浏览器等常用软件缓存（保留账号、密码与聊天记录主库）。
   - **软件连根卸载 & 孤儿残留清理**：自动检索目标应用散落在 `~/Library` 下 12 处沙盒、容器、配置与 `LaunchAgents` 开机自启项，彻底告别“拖进废纸篓卸不干净”。
   - **大文件雷达**：按 `≥ 100MB / 500MB / 1GB` 快速定位磁盘空间占用大户。

---

## 构建与安装

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh --install
open -a /Applications/QuickFind.app
```

运行单元测试：

```bash
swift test
```

---

## 开源协议

基于 [MIT License](./LICENSE) 开源。
