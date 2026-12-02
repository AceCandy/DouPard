<div align="center">

<img src="docs/assets/icon.png" width="112" height="112" alt="DouPard Icon" />

# 斗豹划词 · DouPard

**轻量级 macOS 原生全局 AI 划词助手**

*告别笨重的网页套壳客户端 — 在任意桌面应用中划选即问，原生深色毛玻璃流式小窗 + 豆包原版自然语音朗读*

[![Release](https://img.shields.io/github/v/release/AceCandy/DouPard?label=Download&color=2962FF)](https://github.com/AceCandy/DouPard/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/AceCandy/DouPard)
[![Arch](https://img.shields.io/badge/Apple%20Silicon-arm64-2962FF)](https://github.com/AceCandy/DouPard)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Build](https://github.com/AceCandy/DouPard/actions/workflows/build.yml/badge.svg)](https://github.com/AceCandy/DouPard/actions/workflows/build.yml)
[![License](https://img.shields.io/badge/License-MIT-22C55E)](LICENSE)

</div>

---

## 界面预览

### 原生划词结果小窗
划选任意应用中的文字后直接弹出非抢占式深色毛玻璃卡片，支持 SSE 流式输出、置顶常驻、一键替换选中文本、插入到下方、原版自然人声朗读、重新生成与底部多轮追问。

<div align="center">
  <img src="docs/assets/result-popover.png" width="460" alt="原生结果悬浮小窗" />
</div>

### 极简「去线留白」原生设置中心

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/settings-selection.png" alt="AI 划词设置" />
      <br />
      <sub><b>AI 划词</b> · 实时交互预览、外观切换与禁用应用管理</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/settings-skills.png" alt="技能管理拖拽排序" />
      <br />
      <sub><b>技能管理</b> · 拖拽跨区排序与自定义 <code>{selection}</code> 提示词</sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img src="docs/assets/settings-account.png" width="66%" alt="豆包账号与每日签到" />
      <br />
      <sub><b>豆包账号</b> · 原生扫码登录、可用额度查询与启动静默每日签到</sub>
    </td>
  </tr>
</table>

---

## 核心特性

- **系统级全局划词**：在浏览器、IDE、PDF、微信、笔记等任意 macOS 应用中拖选或双击文字即可弹出悬浮工具栏，支持「直观（图标+文字）」与「极简（纯图标）」两种外观。
- **拖拽式技能管理**：内置「问问豆包 / 翻译 / 解释 / 总结 / AI 搜索 / 润色 / 朗读 / 复制」，支持直接跨区拖拽排序（前 4 项展示于主工具栏，其余自动收纳进「更多」下拉菜单），支持自定义技能名称、图标与 `{selection}` 提示词模板。
- **原生深色毛玻璃结果小窗**：基于非抢占式 `NSPanel` 与 SwiftUI 打造，SSE 逐字流式输出，内置替换选中文本、插入下方、朗读、复制、重生成、赞/踩、翻译语种切换与多轮连续追问。
- **原版神经网络语音朗读**：直连豆包 WebSocket 语音流接口（默认「温柔桃子」音色），按句流式播放自然人声 AAC 音频；未登录或离线时平滑回退 macOS 本地高品质语音。
- **原生账号登录与每日签到**：无需网页套壳，直接通过原生二维码弹窗扫码登录豆包，支持额度查询、一键签到及每日启动自动静默签到。
- **最小化权限设计**：常规划词**仅需 1 项「辅助功能」权限**（接入系统级分布式通知，开启开关后秒级自动生效）；图片/不可复制区域 OCR 所需的「屏幕录制」按需开启，绝不打扰。
- **应用黑名单**：可在划词悬浮栏 `···` 菜单中一键对当前前台应用禁用，或在设置页随时增删。

---

## 下载与安装

### 方式一：直接下载（推荐）

前往 [GitHub Releases](https://github.com/AceCandy/DouPard/releases/latest) 下载最新的 `DouPard.zip`，解压后将 `DouPard.app` 拖入「应用程序（`/Applications`）」即可运行。

> **首次打开提示“无法验证开发者 / 已损坏”？**  
> 本项目为免费开源软件，采用本地自签名（Ad-hoc）而非 Apple 付费开发者证书。在终端执行以下命令移除下载隔离属性即可正常打开：
> ```bash
> xattr -cr /Applications/DouPard.app
> ```

### 方式二：从源码编译

环境要求：macOS 14.0 (Sonoma) 及以上、Apple Silicon (`arm64`)、Xcode Command Line Tools (`xcode-select --install`)。

```bash
git clone https://github.com/AceCandy/DouPard.git
cd DouPard

# 编译并直接安装到 /Applications/DouPard.app 同时启动
./scripts/build.sh --install
```

其他构建选项：

```bash
# 仅编译至 dist/DouPard.app
./scripts/build.sh

# 编译并打包分发压缩包 dist/DouPard.zip
./scripts/build.sh --zip
```

---

## 项目结构

```text
DouPard/
├── Sources/
│   ├── main.swift                   # 入口、AppDelegate、菜单栏与划词主流程
│   ├── AppModel.swift               # 状态中枢、技能排序、黑名单持久化与实时权限检测
│   ├── SettingsView.swift           # 去线留白原生设置中心、拖拽排序与扫码/技能弹窗
│   ├── MainWindowController.swift   # 设置窗口控制器
│   ├── FloatingToolbarPanel.swift   # 非抢占式划词悬浮工具栏
│   ├── NativeResultPanel.swift      # 原生深色毛玻璃结果小窗与流式音频队列播放器
│   ├── DoubaoAPIBridge.swift        # 后台静默协议引擎（扫码/签到/翻译/SSE/WebSocket TTS）
│   ├── SelectionMonitor.swift       # 全局鼠标拖选与双击/三击选词监听
│   ├── TextExtractor.swift          # 三级取词引擎（Accessibility → 剪贴板 → 可选 OCR）
│   ├── ScreenCapture.swift          # ScreenCaptureKit 选区截图
│   └── OCREngine.swift              # Apple Vision 本地文字识别
├── Resources/
│   ├── Info.plist                   # Bundle 配置 (local.doupard.select)
│   └── AppIcon.icns                 # 1024×1024 多分辨率 macOS 应用图标
├── scripts/
│   ├── build.sh                     # 一键编译、签名、打包与安装脚本
│   └── generate-icon.swift          # 原生 CoreGraphics 图标绘制源码
├── docs/
│   ├── assets/                      # README 预览截图与应用图标
│   └── reverse-engineering.md       # 架构与协议分析记录
├── CHANGELOG.md
└── LICENSE
```

---

## 常见问题

<details>
<summary><b>为什么需要「辅助功能」权限？需要「屏幕录制」吗？</b></summary>

- **辅助功能（唯一必需）**：macOS 沙箱要求外部应用监听跨 App 鼠标划选动作并读取选中文字（`AXSelectedText` / 模拟复制）时必须开启辅助功能。开启后应用会通过 `com.apple.accessibility.api` 通知在 1 秒内自动生效并热重载监听。
- **屏幕录制（完全可选）**：日常在网页、编辑器、文档、聊天软件中划选普通文字**不需要**屏幕录制权限；仅当你在「通用 → 取词模式」切换到「智能 OCR」以识别图片中的文字时才需要按需开启。

</details>

<details>
<summary><b>重新编译覆盖安装后，划词没有反应怎么办？</b></summary>

由于本地采用 ad-hoc 签名，重新编译会导致二进制签名哈希变化，macOS TCC 可能会使旧授权失效。前往 **系统设置 → 隐私与安全性 → 辅助功能**，将「斗豹划词」开关关闭再重新打开（或删除后重新添加）即可立即恢复。

</details>

---

## 免责声明与开源协议

- 本项目仅供个人学习 macOS AppKit / SwiftUI 桌面开发与跨进程交互技术研究，与字节跳动 / 豆包官方无任何隶属关系。
- 所有账号会话均仅保存在本机 macOS 系统沙箱容器内，不经过任何第三方中转服务器。
- 本项目基于 [MIT License](LICENSE) 开源。
- 感谢 [LINUX DO](https://linux.do/) 社区提供的技术交流环境。
