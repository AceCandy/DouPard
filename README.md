<div align="center">

<img src="docs/assets/icon.png" width="112" height="112" alt="DouPard Icon" />

# 斗豹划词 · DouPard

**轻量级跨平台原生全局 AI 划词助手（macOS & Windows）**

*告别笨重的网页套壳客户端 — 在任意桌面应用中划选即问，原生深色毛玻璃流式小窗 + 豆包原版自然语音朗读*

[![Release](https://img.shields.io/github/v/release/AceCandy/DouPard?label=Download&color=2962FF)](https://github.com/AceCandy/DouPard/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20arm64-000000?logo=apple&logoColor=white)](https://github.com/AceCandy/DouPard/releases/latest)
[![Windows](https://img.shields.io/badge/Windows-10%2F11%20x64-0078D4?logo=windows&logoColor=white)](https://github.com/AceCandy/DouPard/releases/latest)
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

### 极简「去线留白」原生设置中心（macOS & Windows 11 实机）

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/settings-selection.png" alt="macOS AI 划词设置" />
      <br />
      <sub><b>macOS · AI 划词</b> · 实时交互预览、外观切换与禁用应用</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/windows-settings.png" alt="Windows 11 MyGo 原生界面" />
      <br />
      <sub><b>Windows 11 · MyGo 原生 GPU 渲染</b> · 仅 ~6.6 MB 压缩包，零依赖</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/settings-skills.png" alt="技能管理拖拽排序" />
      <br />
      <sub><b>技能管理</b> · 拖拽跨区排序与自定义 <code>{selection}</code> 提示词</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/settings-account.png" alt="豆包账号与每日签到" />
      <br />
      <sub><b>豆包账号</b> · 原生扫码登录、可用额度查询与启动静默每日签到</sub>
    </td>
  </tr>
</table>

---

## 核心特性

- **双平台超轻量原生架构**：
  - **macOS**：纯 Swift / SwiftUI / AppKit（`arm64`，压缩包仅 **~1.7 MB**）。
  - **Windows**：纯 Go + **[MyGo](https://mygo.run/zh)** Direct3D 11 GPU 原生 UI + 系统自带 WebView2（`x64` 单文件绿色便携版，压缩包仅 **~6.6 MB**，**无需 .NET 运行时，无需额外权限弹窗**，解压即用）。
- **系统级全局划词**：在浏览器、IDE、PDF、微信、笔记等任意应用中拖选或双击文字即可弹出悬浮工具栏，支持「直观（图标+文字）」与「极简（纯图标）」两种外观。
- **拖拽式技能管理**：内置「问问豆包 / 翻译 / 解释 / 总结 / AI 搜索 / 润色 / 朗读 / 复制」，支持直接跨区拖拽排序（前 4 项展示于主工具栏，其余自动收纳进「更多」下拉菜单），支持自定义技能名称、图标与 `{selection}` 提示词模板。
- **原生深色毛玻璃结果小窗**：非抢占式悬浮展示，SSE 逐字流式 Markdown 渲染，内置替换选中文本、插入下方、朗读、复制、重生成、赞/踩、翻译语种切换与多轮连续追问。
- **原版神经网络语音朗读**：直连豆包 WebSocket 语音流接口（默认「温柔桃子」音色），按句流式播放自然人声 AAC 音频；未登录或离线时平滑回退系统语音。
- **原生账号登录与每日签到**：无需网页套壳，直接通过原生二维码弹窗扫码登录豆包，支持额度查询、一键签到及每日启动自动静默签到。
- **应用黑名单**：可在划词悬浮栏 `···` 菜单中一键对当前前台应用禁用，或在设置页随时增删。

---

## 下载与安装

前往 **[GitHub Releases](https://github.com/AceCandy/DouPard/releases/latest)** 按系统选择对应版本下载：

| 平台 | 下载包 | 体积 | 安装方式 |
|---|---|---|---|
| **macOS** (14.0+ / Apple Silicon) | `DouPard-macos-arm64.zip` | ~1.7 MB | 解压后将 `DouPard.app` 拖入「应用程序」运行 |
| **Windows** (10/11 / x64) | `DouPard-windows-x64.zip` | ~6.6 MB | 绿色单文件，解压后直接双击 `DouPard.exe` 运行 |

> **macOS 首次打开提示“无法验证开发者 / 已损坏”？**  
> 本项目采用本地自签名（Ad-hoc），在终端执行一行命令移除隔离属性即可：
> ```bash
> xattr -cr /Applications/DouPard.app
> ```
>
> **Windows 首次运行提示 SmartScreen 筛选器？**  
> 点击「更多信息 → 仍要运行」即可；支持右下角托盘常驻与「通用」页开启开机自启。

---

## 从源码编译

### macOS (Swift)
```bash
git clone https://github.com/AceCandy/DouPard.git
cd DouPard
./scripts/build.sh --install
```

### Windows (Go 1.27+ / MyGo，支持任意系统零 cgo 交叉编译)
```bash
git clone https://github.com/AceCandy/DouPard.git
cd DouPard/windows
go tool mygo build -platform windows/amd64 -skip-installer
# 产物位于 windows/dist/windows-amd64/DouPard.exe
```

---

## 项目结构

```text
DouPard/
├── Sources/                         # macOS (Swift / SwiftUI / AppKit) 源码
│   ├── main.swift                   # 入口、AppDelegate、菜单栏与划词主流程
│   ├── AppModel.swift               # 状态中枢、技能排序、黑名单与实时权限检测
│   ├── SettingsView.swift           # 去线留白原生设置中心、拖拽排序与扫码弹窗
│   ├── FloatingToolbarPanel.swift   # 非抢占式划词悬浮工具栏
│   ├── NativeResultPanel.swift      # 原生深色毛玻璃结果小窗与流式音频播放器
│   ├── DoubaoAPIBridge.swift        # 后台静默协议引擎（扫码/签到/翻译/SSE/TTS）
│   └── ...                          # 全局鼠标监听、取词、截图与 Vision OCR
├── Resources/                       # macOS Info.plist 与 AppIcon.icns
├── windows/                         # Windows (Go + MyGo 原生 GPU UI + WebView2) 源码
│   ├── main.go                      # 单实例托管、系统托盘、窗口装配与划词主流程
│   ├── models.go                    # 配置持久化、技能/黑名单模型
│   ├── icons.go                     # 嵌入式图标与矢量 SVG 图标集
│   ├── win32_windows.go             # 纯 Go syscall：WH_MOUSE_LL 钩子、SendInput、无焦点样式
│   ├── bridge.go                    # 隐藏 WebView2 同源协议引擎（扫码/签到/翻译/SSE/TTS）
│   ├── ui_settings.go               # MyGo GPU 绘制去线留白设置中心、拖拽排序与扫码弹窗
│   ├── ui_toolbar.go                # 非抢占式划词悬浮工具栏
│   ├── ui_result.go                 # 深色流式 Markdown 结果小窗（替换/插入/朗读/追问）
│   ├── mygo.json / go.mod           # MyGo 构建配置与 Go 依赖
│   └── resources/                   # Windows 图标资源 (icon.png / tray.png / icon.ico)
├── scripts/                         # macOS 构建脚本与图标生成器
├── docs/                            # 预览截图与协议分析文档
├── .github/workflows/build.yml      # macOS + Windows 双平台自动编译与 Release 发布
├── CHANGELOG.md
└── LICENSE
```

---

## 常见问题

<details>
<summary><b>macOS 为什么需要「辅助功能」权限？Windows 需要吗？</b></summary>

- **macOS**：常规划词**仅需 1 项「辅助功能」权限**（已接入系统通知，开启开关后 1 秒自动生效）；「屏幕录制」完全可选，仅在开启图片 OCR 时按需授权。
- **Windows**：无需任何隐私权限弹窗，通过标准 Win32 低级鼠标钩子取词，打开即用（注：若需在管理员权限运行的窗口内划词，可右键以管理员身份运行 `DouPard.exe`）。

</details>

<details>
<summary><b>macOS 重新编译覆盖安装后划词无反应怎么办？</b></summary>

本地 ad-hoc 重编译会改变签名哈希，前往 **系统设置 → 隐私与安全性 → 辅助功能** 将「斗豹划词」开关关一次再重开即可恢复。

</details>

---

## 免责声明与开源协议

- 本项目仅供个人学习 macOS / Windows 原生桌面开发与跨进程交互技术研究，与字节跳动 / 豆包官方无任何隶属关系。
- 所有账号会话均仅保存在本机系统沙箱目录内，不经过任何第三方中转服务器。
- 本项目基于 [MIT License](LICENSE) 开源。
- 感谢 [LINUX DO](https://linux.do/) 社区提供的技术交流环境。
