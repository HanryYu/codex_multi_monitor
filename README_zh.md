# CodexMonitor

[![macOS](https://img.shields.io/badge/macOS-15.0%2B-blue?logo=apple)](https://www.apple.com/macos/) [![Swift](https://img.shields.io/badge/Swift-6.0%2B-orange?logo=swift)](https://swift.org/) [![License](https://img.shields.io/badge/License-GPLv3-green.svg)](LICENSE) [![Release](https://img.shields.io/github/v/release/HanryYu/codex_multi_monitor)](https://github.com/HanryYu/codex_multi_monitor/releases/latest) [![Downloads](https://img.shields.io/github/downloads/HanryYu/codex_multi_monitor/total)](https://github.com/HanryYu/codex_multi_monitor/releases) [![Platform](https://img.shields.io/badge/Platform-Apple%20Silicon%20%2F%20Intel-lightgrey)](https://github.com/HanryYu/codex_multi_monitor)

[English](README.md) | [中文](README_zh.md) | [日本語](README_ja.md)

一款 macOS 菜单栏应用，实时监控 Codex、Claude、Grok 与 OpenCode Go 的使用额度、重置 credit 和周额度周期启动状态。

<p align="center">
  <img src="https://raw.githubusercontent.com/HanryYu/codex_multi_monitor/main/assets/codexmonitor-screenshot.png" alt="CodexMonitor 截图" width="420">
</p>

---

## 目录

- [功能特性](#功能特性)
- [系统要求](#系统要求)
- [安装方式](#安装方式)
- [获取 API Token](#获取-api-token)
- [使用说明](#使用说明)
- [状态颜色](#状态颜色)
- [常见问题](#常见问题)
- [开源协议](#开源协议)

## 功能特性

- **实时监控** — 从 macOS 菜单栏直接追踪 Codex 使用情况
- **多账户支持** — 监控多个 Codex 账户，轻松切换
- **用量可视化** — 同时显示 5 小时额度和周额度，并支持重置倒计时或绝对时间
- **限额状态** — 5 小时或周额度用尽时显示视觉遮罩和重置倒计时
- **重置 credit 看板** — 在每个账户卡片上显示可用重置次数、发放时间和到期时间
- **智能通知** — 额度过低时预警，并在 5 小时或周额度固定重置时间发送恢复提醒
- **周额度周期启动 (Beta)** — 周额度恢复后，或检测到云端重置导致周额度回到 100% 时，发送一次简短 Codex 请求来启动新的周订阅额度周期
- **5 小时额度定时刷新 (Beta)** — 每天在指定时间用极简、最低思考请求启动新的 5 小时窗口；高级设置支持不同账号单独启停、设置时间和选择轻量模型
- **自动账户同步** — 启动时自动检测本地 Codex 账户并添加
- **OpenCode Go 监控** — 从 OpenCode 官方用量 API 或登录后的官网看板获取真实的 5 小时、周和月额度
- Anti Gravity 额度：接收现有 agy 状态栏输出，[只做被动同步](docs/antigravity-passive-quota.md)，不调用额度接口或读取登录凭据。
- **Codex Reset Radar** — 从 Codex Reset Observatory 获取社区重置预测和已确认的下一次重置时间
- **多语言** — English、中文、日本語
- **版本更新提醒** — GitHub 有新版本时自动提醒

> 周额度周期启动需要开启“自动账户同步”，这样 CodexMonitor 才能在你使用 [cc-switch](https://github.com/HanryYu/cc-switch) 等工具切换账号时捕获每个账号的完整 Codex 登录凭证。未开启时，只能使用当前 Codex 已登录账号执行刷新。主动请求会按账号和周额度 reset key 去重。

## 系统要求

- macOS 15.0+
- Xcode 16+（从源码构建时）
- Swift 6.0+

## 安装方式

### Homebrew（推荐）

```bash
brew install --cask HanryYu/tap/codex-multi-monitor
```

请使用上面的完整 tap token。Homebrew 官方 cask 仓库里也有另一个
`codexmonitor` cask，直接运行 `brew install --cask codexmonitor` 可能会安装到错误应用。

升级：
```bash
brew upgrade --cask HanryYu/tap/codex-multi-monitor
```

如果之前安装过旧的 tap token：
```bash
brew uninstall --cask HanryYu/tap/codexmonitor
brew install --cask HanryYu/tap/codex-multi-monitor
```

### 下载 DMG

1. 前往 [Releases](https://github.com/HanryYu/codex_multi_monitor/releases/latest)
2. 下载 `CodexMonitor-x.x.x.dmg` 文件
3. 打开 DMG，将 **CodexMonitor** 拖入 **Applications** 文件夹
4. 启动 CodexMonitor — 它会出现在菜单栏中

官方发布版使用 Developer ID 签名、经过 Apple notarization，并同时支持 Apple Silicon 和 Intel Mac。

### 从源码构建

```bash
git clone https://github.com/HanryYu/codex_multi_monitor.git
cd codex_multi_monitor
make install
```

或手动：

```bash
swift build -c release
cp -f .build/release/CodexMonitor /Applications/CodexMonitor.app/Contents/MacOS/
open /Applications/CodexMonitor.app
```

## 获取 API Token

### 方式 1：自动账户管理（推荐）

CodexMonitor 可以自动检测和管理你的 Codex 账户。只需启动应用 — 它会自动扫描本地认证数据、导入账户，并处理 token 刷新和去重。

> 如果你使用 [cc-switch](https://github.com/HanryYu/cc-switch) 或手动切换 token，请保持“自动账户同步”开启；CodexMonitor 会保存每个切换过账号的完整登录凭证，用于全账号周额度周期启动。

### 方式 2：浏览器 Network 面板

1. 在浏览器中打开 [chatgpt.com/codex/cloud/settings/analytics](https://chatgpt.com/codex/cloud/settings/analytics) 并**登录**
2. 打开开发者工具（Mac 上按 `⌘⌥I`）→ **Network** 标签
3. 页面会自动加载使用数据 — 查找 `wham/usage` 请求
4. 点击该请求 → **Headers** → 复制 `Authorization: Bearer ***` 的值
5. 将 token（不含 `Bearer ` 前缀）粘贴到 CodexMonitor

### 方式 3：本地命令提取

如果你安装了 [Codex CLI](https://github.com/openai/codex)，可以用本地命令提取 token：

```bash
cat ~/.codex/auth.json | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['tokens']['access_token'])"
```

复制输出结果并粘贴到 CodexMonitor。

### Claude、Grok 与 OpenCode Go

CodexMonitor 支持 Codex、Claude、Grok 和 OpenCode Go 四种账户类型：

- **本地自动导入**：Claude Code 优先读取 `~/.claude/.credentials.json`，否则静默读取 macOS 钥匙串中的 `Claude Code-credentials`；需要授权时不会弹出密码框，可手动粘贴 Token。凭据读取有缓存、失败后延迟重试，并发刷新会合并。Grok Build 从 `~/.grok/auth.json` 读取。
- **Claude 凭据续期**：access token 即将过期时使用 OAuth refresh 流程，轮换后的凭据会静默写回原存储。写入失败时先在内存中保留新凭据并稍后重试；写回成功前若重启应用，可能需要重新登录 Claude Code。
- **手动添加**：先选择 Agent 类型，再粘贴 Bearer token。输入框也接受完整的 `Authorization: Bearer ...` 文本，以及 Claude/Grok 的本地 auth JSON。
- **Claude Cookie**：登录 claude.ai 后，在开发者工具 Network 中打开 usage 请求，复制完整 `Cookie` 请求头；也支持 `sessionKey=…` 或原始 `sk-ant-sid01-…` 值。界面会明确显示识别结果为 Cookie 或 OAuth Token，Cookie 使用独立网页接口，不走 OAuth 续期或读取 CLI 凭据。
- **Claude 组织选择**：优先使用该账号设置的组织 ID（也可粘贴完整 usage 请求地址），其次使用 Cookie 中的 `lastActiveOrg`，只有一个组织时自动选中。多个组织无法确定时会提示填写，不会默认显示第一个。组织设置支持备份与云同步。
- **Claude 错误提示**：区分登录过期、网页访问验证、限流和额度数据缺失；缺失的额度不会显示为 0%。网页接口未公开，可能随服务端更新而变化。
- **Grok token**：可从 Grok CLI 请求的 `Authorization` 请求头复制 Bearer token，或直接把 `~/.grok/auth.json` 内容粘贴到 Grok 类型的 token 输入框。
- **Grok 网页登录态**：打开 `https://grok.com/?_s=usage`，在开发者工具 Network 中选择 `GetGrokCreditsConfig` 请求，复制完整的 `Cookie` 请求头并粘贴。网页模式兼容原始 Protobuf 与 gRPC-Web 响应，并检查 RPC 状态。瞬时故障最多重试一次；凭据过期和访问拒绝直接提示。
- **Grok 额度缺失**：CLI 未提供周百分比时，使用同一 token 查询网页额度，再尝试单独的月度预算；无有效数据时保留未知，不显示为 0%。自动恢复仅允许匹配当前账号的本地 CLI 凭据，不会用另一个本地账号替换网页 Cookie；缺少本地刷新凭据时需要重新登录或更新 token。

Claude OAuth 额度来自 `https://api.anthropic.com/api/oauth/usage`，Cookie 额度来自 `https://claude.ai/api/organizations/{organizationID}/usage`，均显示服务端提供的 5 小时及周额度；Grok 本地模式读取 CLI billing，网页模式读取 `GetGrokCreditsConfig` 的共享周额度。应用会尝试自动刷新本地 Claude/Grok 凭证；刷新凭证无效时，再运行 `claude` 或 `grok login` 重新登录。

Claude 用量查询使用 5 分钟缓存。收到 HTTP 429 时至少暂停请求 15 分钟，遵守更长的 `Retry-After`，连续限流会延长冷却时间；重启应用不会清除已保存的冷却时间。冷却期间最多显示 30 分钟前的缓存，并明确标注获取时间；没有有效缓存时显示可重试时间。用量查询被限流本身并不代表账号额度耗尽。

**OpenCode Go**：手动添加账号并粘贴 API Key（`sk-…` 或 `Bearer sk-…`），应用通过官方 `GET https://opencode.ai/zen/go/v1/usage` 读取额度，无需 Workspace ID。Console 账号请粘贴 `__Host-console_session=…` 或登录后的完整 Cookie 请求头。应用通过 `/console/api/orgs` 自动发现工作区，再携带 `x-org-id` 请求 `/console/api/go/status`。可选 Workspace ID 支持 `org_…`、`wrk_…`、`wk_…` 及完整 Console 地址。旧 `auth` / `__Host-auth` Cookie 保留兼容路径，但已迁移的账号可能需要重新登录并更新 Console Cookie，仅旧 `auth` 不一定有效。[最新额度规则](https://opencode.ai/docs/go/#usage-limits)按模型倍率折算，5 小时和周上限分别对应月额度的 20% 和 50%；应用直接使用服务端折算后的额度及重置时间，不用本地费用估算。刷新失败时，只保留同账号、同凭证及同工作区 30 分钟内最后一次成功的数据并标记“缓存”。

## 使用说明

1. 从应用程序文件夹启动 **CodexMonitor**
2. 点击菜单栏图标查看账户
3. 启动时自动检测账户 — 或点击 **+** 手动添加
4. 在设置里选择自动刷新间隔，默认是 5 分钟
5. 如果希望自动启动新的周额度周期，请在设置里开启 **每周额度周期**
6. 在账户卡片中展开重置 credit 行，可以查看每次 credit 的发放时间和到期时间

### Codex Reset Radar

紧凑的 Radar 卡片默认显示未来 24 小时社区预测。当 Codex Reset Observatory 提供明确的未来重置公告时，菜单会显示 **Next Reset Confirmed**、`100%`，并按照设置中的“相对时间”或“绝对时间”展示下一次重置。点击卡片或短暂停留，可展开详情面板，查看原始信号、24/48 小时数据、本地与来源时区、数据延迟提示、刷新按钮和来源链接。

Codex Reset Observatory 是独立社区项目，与 OpenAI 无隶属或合作关系。它提供的是全局社区重置信号；个人账户卡片里的额度窗口仍以账号的真实数据为准。

## 状态颜色

| 颜色 | 含义 |
|------|------|
| 🟢 绿色 | 剩余额度 > 50% |
| 🟡 黄色 | 剩余额度 20-50% |
| 🔴 红色 | 剩余额度 < 20% |

Reset Radar 使用语义状态色：蓝色表示已确认的未来重置，绿色表示已观察到重置完成，橙色表示数据延迟，红色表示刷新失败。

当达到限额（5 小时或周限额）时，状态区域会显示 "Limit Reached" 遮罩和预计重置时间。
开启额度恢复提醒后，CodexMonitor 会直接为该重置时间预约系统通知，而不是等下一次用量刷新后再提醒。

可用的重置 credit 会显示在额度卡片下方。展开后可以查看每个 credit 的发放时间和到期时间。

## 常见问题

**菜单栏图标不显示？**
- 打开活动监视器检查 — 应用可能已在运行。强制退出后重新启动。

**首次启动时"未找到账户"？**
- 确保你已经在本地使用过 Codex 至少一次，或通过 **+** 按钮手动添加 token。

**周额度周期启动没有执行？**
- 确认已开启 **每周额度周期** 和 **自动账户同步**，本机能找到 Codex CLI，并且该账号已经保存完整 Codex 登录凭证。CodexMonitor 会按账号去重主动请求，同一账号 5 分钟内也不会重复执行。

**DMG 打不开 / "未识别的开发者"？**
- 请从官方 [Releases](https://github.com/HanryYu/codex_multi_monitor/releases/latest) 页面下载最新 notarized DMG 后重新安装。

## 开源协议

[GPLv3](LICENSE) — © 2026 Ryan Hansen
