# SuperMonitor

极简悬浮式 macOS AI 额度与实时工作态监测应用（纯 SwiftPM + SwiftUI + `codexbar` CLI）。

## 核心特性

* **边缘吸附黑色悬浮球**：常驻贴边显示 360° 完整圆盘的内侧半圆（均分为 4 个 45° 扇形），承载 **Codex、Claude、Gemini、Antigravity** 四个 Agent 图标及外沿剩余额度微弧；平时轻巧收拢，悬停平滑放大，拖拽离边自动展开为满圆并持续旋转，松手丝滑回弹吸附。
* **实时工作态霓虹流光**：本地低开销实时监测各 Agent 工作态（零云端上报），工作时对应图标亮起品牌主题色呼吸灯，并在圆盘边缘呈现柔和渐入渐出的流光霓虹阴影。
* **Apple 毛玻璃详情面板**：点击扇形展开暗色液态玻璃面板，支持按 Agent 独立切换 **能量条（方案 C）** 与 **环形仪表（方案 D）** 两种额度展示样式。
* **Token 消耗与缓存趋势图**：内置 Swift Charts 双折线图（支持 `30m / 1h / 24h / 7d / 30d` 切换），展示本地 Token 消耗、缓存命中量、等效 API 价值与缓存已省金额（USD），并展示 `codexbar CLI` 校准的模型单价。
* **额度提醒（macOS 原生通知 + 进程内原生 iMessage）**：
  * 支持预警 / 告急双档阈值、同一重置周期去重、额度重置满血提醒及单平台静音；
  * **iMessage 手机提醒**：原生内置于 `SuperMonitor.app` 进程内（零 `LaunchAgent`），只读监测本机「信息」登录的 Apple ID，支持填写任意接收方 Apple ID / 手机号。
  * > **iMessage 提醒注意事项**：
    > 1. 如果接收方与 Mac 发件端为**同一个 Apple ID（给自己发消息）**，苹果多端已读同步机制可能导致 iPhone 锁屏静默不弹窗；建议 Mac 登录备用 Apple ID 发往手机主号。
    > 2. 首次使用前，请先在 Mac 自带「信息」App 中手动给接收方发送过至少 1 条消息建立会话，并在系统授权弹窗中允许 SuperMonitor 控制「信息」。
* **GitHub Releases 轻量原生自动更新**：
  * 首次安装只需拖入一次 `.dmg`，后续更新可直接在 App 内检查 GitHub Releases，通过 `URLSession` 下载 `.zip` 并经 `CryptoKit` 校验 `SHA-256` 后自动替换并重启（不经过浏览器隔离标记）。
* **安全与防风控**：
  * 额度采集委托给本机 `codexbar` CLI；
  * **Claude** 仅走官方 `claude` CLI（`--source cli`），不抓浏览器 Cookie；未连接时明确提示暂无数据；
  * **Gemini App** 采用 15 分钟低频刷新 + 限流退避保护。
* **零 `DerivedData` 污染**：开发构建产物完全隔离在项目内 `.dev-build/` 并写入 `.metadata_never_index`，不会被 macOS Spotlight 索引。

## 本地开发

```bash
# 运行核心单元测试
swift test

# 单次构建并启动（产物隔离在 .dev-build/）
./scripts/dev.sh

# 监听 Sources/ 变动自动增量重编并重启
./scripts/dev.sh --watch
```

## 打包与自动发布（GitHub Actions）

### 1. 本机手动打包

```bash
# 使用本机永久代码签名证书（推荐，更新覆盖 /Applications 时可保留完全磁盘访问/自动化/辅助功能权限）
VERSION=0.1.0 SIGNING_IDENTITY="SuperMonitor Local" ./scripts/build-dmg.sh

# 或 Ad-hoc 签名打包
VERSION=0.1.0 ./scripts/build-dmg.sh
```

脚本会在 `dist/` 中同时产出：
- `SuperMonitor-<version>-arm64.dmg` 及 `.dmg.sha256`（首次安装用）
- `SuperMonitor-<version>-arm64.zip` 及 `.zip.sha256`（App 内自动更新用）

### 2. GitHub Actions 自动发包

推送 `v*` 版本标签即可自动触发 [.github/workflows/release.yml](.github/workflows/release.yml) 完成单元测试、打包与 GitHub Release 发布（也可在 Actions 页面手动触发 `workflow_dispatch`）：

```bash
git tag v0.1.0
git push origin v0.1.0
```

### 3. 可选：为自动更新保留 macOS 隐私权限（持久化签名证书）

如果希望通过 GitHub Actions 发布的版本在你本机自动更新后**自动保留完全磁盘访问、iMessage 自动化与辅助功能权限**：
1. 在 macOS「钥匙串访问」→ 证书助理 → 创建证书（名称如 `SuperMonitor Local`，类型选择 **代码签名**）；
2. 将该证书导出为 `.p12` 并执行 `base64 -i cert.p12 | pbcopy`；
3. 在仓库 `Settings → Secrets and variables → Actions` 中添加 3 个 Secret：
   - `SIGNING_CERT_P12_BASE64`
   - `SIGNING_CERT_PASSWORD`
   - `SIGNING_IDENTITY`（证书名称，如 `SuperMonitor Local`）

未配置上述 Secret 时，工作流会自动回退到 Ad-hoc 签名并正常发布。
