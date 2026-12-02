# 斗豹划词 (DouPard)

轻量级 macOS 原生全局 AI 划词助手，基于 Swift / SwiftUI / AppKit 构建，无需运行完整浏览器壳客户端即可在任意桌面应用中使用 AI 划词、原生流式结果小窗、豆包神经网络自然语音朗读、扫码登录与每日签到。

## 核心特性

- **系统级全局划词**：在任意 App 中拖选或双击文字，弹出非抢占式悬浮工具栏（支持「直观 / 极简」两种外观与自定义自动收起时间）。
- **拖拽式技能管理**：内置「问问豆包 / 翻译 / 解释 / 总结 / AI 搜索 / 润色 / 朗读 / 复制」，支持直接拖拽自由排序与跨区调整（前 4 项展示于工具栏，其余自动收纳进「更多」菜单），支持新建/编辑自定义 `{selection}` 提示词技能。
- **原生深色毛玻璃结果小窗**：流式 SSE 输出回复，支持置顶、替换选中文本、插入到下方、一键复制、重新生成、翻译语种切换及底部多轮「继续提问」。
- **原版自然语音朗读**：直连豆包神经网络语音流接口（默认「温柔桃子」音色 `zh_female_taozi_conversation_v4_wvae_bigtts`），按句流式播放 AAC 音频；离线时自动平滑回退系统高品质人声。
- **原生豆包账号与每日签到**：支持原生扫码登录、额度查看、一键签到与启动时自动静默每日签到。
- **最小化权限**：常规划词仅需 1 项「辅助功能」权限（系统通知实时刷新）；图片 OCR 所需的「屏幕录制」按需启用。
- **应用黑名单**：支持在悬浮栏中一键对当前前台应用禁用划词，或在设置页统一管理。

## 目录结构

```text
.
├── Sources/                     # Swift 源码
│   ├── main.swift               # 入口、AppDelegate、菜单栏与划词主流程
│   ├── AppModel.swift           # 状态中枢、技能与黑名单持久化、实时权限检测
│   ├── SettingsView.swift       # 设置窗口（去线留白、拖拽技能管理、账号与通用）
│   ├── MainWindowController.swift
│   ├── FloatingToolbarPanel.swift # 悬浮工具栏
│   ├── NativeResultPanel.swift  # 原生深色毛玻璃流式小窗与神经网络语音队列播放器
│   ├── DoubaoAPIBridge.swift    # 后台豆包协议引擎（扫码/签到/翻译/SSE/WebSocket TTS）
│   ├── SelectionMonitor.swift   # 全局鼠标划选监听
│   ├── TextExtractor.swift      # 辅助功能 + 剪贴板 + 可选 OCR 提取
│   ├── ScreenCapture.swift      # ScreenCaptureKit 选区截图
│   └── OCREngine.swift          # Vision 本地文字识别
├── Resources/
│   ├── Info.plist               # 应用元信息 (local.doupard.select)
│   └── AppIcon.icns             # 多分辨率 macOS 应用图标
├── scripts/
│   ├── build.sh                 # 一键编译、签名、打包与安装脚本
│   └── generate-icon.swift      # 图标绘制源码
└── docs/
    └── reverse-engineering.md   # 豆包划词架构与协议分析笔记
```

## 编译与运行

环境要求：macOS 14.0+ (Apple Silicon)、Xcode Command Line Tools (`swiftc`)。

```bash
# 仅编译至 dist/DouPard.app
./scripts/build.sh

# 编译并打包 dist/DouPard.zip
./scripts/build.sh --zip

# 编译并安装到 /Applications/DouPard.app 同时启动
./scripts/build.sh --install
```
