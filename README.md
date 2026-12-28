# SuperMonitor

极简悬浮式 macOS AI 额度与实时工作态监测应用，基于原生 SwiftUI 构建，底层额度采集依托 [`codexbar`](https://github.com/steipete/CodexBar) CLI。

## 核心功能

* **边缘吸附悬浮圆盘**
  * 常驻贴靠屏幕任意边缘，以半圆形态呈现 4 个均分扇形，分别对应 **Codex、Claude、Gemini、Antigravity** 四个 AI Agent，并沿外圈展示实时剩余额度微弧。
  * 平时轻巧收拢不遮挡视线，鼠标悬停平滑展开；拖拽离边时自动展开为完整圆形并匀速旋转，松手后平滑回弹贴边。
* **实时工作态霓虹流光**
  * 100% 本地低开销监测各 Agent 运行状态，工作时对应图标亮起品牌主题色呼吸灯，圆盘边缘浮现渐入渐出的流光霓虹阴影。
* **Apple 液态玻璃详情面板**
  * 点击任意扇形展开暗色毛玻璃详情卡片，支持为每个 Agent 独立切换 **能量条** 与 **环形仪表** 两种额度展示视图。
* **Token 消耗与缓存趋势分析**
  * 内置 Swift Charts 双折线图，支持 `30m / 1h / 24h / 7d / 30d` 时间范围切换，直观展示总 Token 消耗与缓存命中趋势。
  * 同步统计当前筛选区间内的 **消耗 Tokens、命中缓存、等效 API 价值与缓存已省金额（USD）**，并标注 `codexbar CLI` 校准的模型单价。
* **跨平台项目消耗统计**
  * 底部独立入口查看每个代码项目的总 Token 消耗、等效 USD 价值与分 Agent 堆叠占比条，自动跨 **Antigravity / Codex / Claude** 合并同一项目（临时对话独立折叠）。
  * 支持 `24h / 7d / 30d / 全部` 时间范围、按 Agent 筛选与按 Token / 费用排序；点击项目可展开查看缓存命中率、缓存已省金额、各 Agent 明细并在 Finder 中定位目录。
* **额度提醒（macOS 系统通知 + iMessage 手机提醒）**
  * 支持预警 / 告急双档低额度阈值、同一重置周期内自动去重、额度重置满血提醒及单平台独立静音。
  * **原生进程内 iMessage 提醒**：自动只读监测本机「信息」登录的 Apple ID，支持推送到指定 Apple ID 或手机号。
  * > **iMessage 使用提示**：
    > 1. 若接收方与 Mac 发件端为**同一个 Apple ID（给自己发消息）**，苹果多端已读同步机制可能导致 iPhone 锁屏静默不弹窗；推荐使用 Mac 登录备用 Apple ID 发往手机主号。
    > 2. 首次使用前，请先在 Mac 自带「信息」App 中手动向接收方发送过至少 1 条消息以建立会话，并在系统弹窗中允许 SuperMonitor 控制「信息」。
* **应用内自动更新**
  * 首次安装后，后续版本可直接在面板或菜单栏内从 GitHub Releases 检查更新，自动校验 `SHA-256` 完整性并完成替换重启。
* **隐私与防风控设计**
  * 所有状态监测与历史统计均在本地完成，无第三方后端上报。
  * **Claude** 仅通过官方 `claude` CLI（`--source cli`）采集，不抓取浏览器 Cookie；未连接时明确提示暂无数据。
  * **Gemini App** 采用低频刷新与限流自动退避保护，降低风控风险。

## 环境要求与安装

* **系统要求**：macOS 14.0+（Apple Silicon）
* **前置依赖**：本机需已安装并配置 [`codexbar`](https://github.com/steipete/CodexBar) CLI
* **安装方式**：前往本仓库 [Releases](https://github.com/Jiongoh/SuperMonitor/releases) 下载最新 `.dmg` 拖入「应用程序」即可；后续更新可直接在应用内一键完成。

### 按需权限说明

| 权限 | 用途 |
| :--- | :--- |
| **完全磁盘访问权限** | 用于 `codexbar` 读取 Gemini App 额度状态（按需开启） |
| **自动化（控制「信息」）** | 用于通过 iMessage 发送额度提醒至手机（按需开启） |
| **辅助功能** | 用于实时检测 Gemini App 工作状态指示灯（按需开启） |

## 鸣谢

* **[CodexBar](https://github.com/steipete/CodexBar)**：特别感谢 CodexBar 项目及 `codexbar` CLI，SuperMonitor 的多平台 AI 额度采集与模型单价校准能力均依托 CodexBar 实现。
* **[shadcn/ui](https://ui.shadcn.com/)**：详情面板的暗色卡片层次、标签切换与微动效设计参考了 shadcn/ui 与 Apple HIG 设计语言。
