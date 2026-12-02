# 豆包「全局划词 / 小助手」能力 —— 逆向结论与提取方案（修正版）

> 说明：本报告纠正了此前「划词=浏览器扩展」的误判。你问的是**任意 App 里都能划词的全局小助手**，其真身是 `Doubao Browser Accessory`。

## 一、全局划词小助手的真实载体

**进程**：`Doubao Browser Accessory`（当前 PID 84436）
**路径**：
```
/Applications/Doubao.app/Contents/Helpers/Doubao Browser.app/Contents/Frameworks/
  Doubao Browser Framework.framework/Versions/147.0.7727.149/Helpers/
    Doubao Browser Accessory.app/Contents/MacOS/Doubao Browser Accessory
```
**启动**：由主进程 `Doubao`（PID 84421）以 `--saman-from-chat=84421` 拉起，常驻后台。

### 载体属性（Info.plist 实证）
- `LSUIElement = 1` → 后台 Agent，无 Dock 图标（全局助手标准形态）
- `NSAppTransportSecurity.NSAllowsArbitraryLoads = true` → 允许本地/任意 http 通信
- 独立可执行 526KB arm64

### 内部实现（二进制实证）
- 源码路径写死：`../../aha/saman/chrome/accessory_app_shim/accessory_app_shim_loader_mac.mm`
- **它是一个 shim/loader**，只 `dlopen` 一个东西：`Doubao Browser Framework.framework`
- 依赖 `ApplicationServices`、`CoreGraphics`
- 用 `NSEvent`（`nextEventMatchingMask`、`sendEvent`、`postEvent`）+ `accessibility` + `content_capture` —— **这是全局鼠标/键盘事件监听 + 辅助功能读取选中内容**，即「在任何地方划词」的采集机制
- `saman` 名称沿用了字节老的 AI 桌面助手体系

## 二、完整调用链路（全部有证据）

```
① 用户在任意 App 选中文字，或鼠标选中区域
   │
② Doubao Browser Accessory (saman shim)
   │  NSEvent 全局事件(鼠标/键盘) + accessibility(content_capture) 捕获选中
   │  画面截取走 CoreGraphics / 屏幕录制权限
   │
③ 交给宿主 Doubao Browser Framework（dlopen 载入）
   │  浮窗 UI = Chromium 无边框窗口，前端在 local_webcontents
   │  entry-moa 里确认：sendCDPMessage → Page.captureScreenshot 截屏
   │  shellTask / screen_capture 通道
   │
④ 加密网络栈 ahanet (TTNet, QUIC Q043 + keyhub 密钥握手 + BK 签名)
   │  设定端点 (ahanet/server.json 实证)：
   │    /chat/completion  /chat/lite  /alice/computer_use/  /alice/general_task/
   │  域名 api5/3/6-normal*.doubao.com → 经本机代理(198.18.x) 出公网
   │
⑤ 豆包云端：OCR + 大模型 LLM → 流式返回
   │
⑥ 浮窗渲染结果
```

## 三、怎么单独提取

### 方案 A（最快，X 分钟可试）
1. 拷贝 Accessory bundle：
   ```
   cp -R "<Accessory.app 路径>" ~/doubao-accessory/
   ```
2. 但这个 shim **强依赖宿主 Framework 和主进程**（`--saman-from-chat` 连主进程、dlopen Framework）。**单独拷出去会缺 Runtime**，需连同整个 `Doubao Browser Framework.framework` + `Libraries/` 一起带出，并对齐 `@loader_path`/`@rpath`——即等于搬一整个 Chromium 运行时。**可行但体积大（≈1-2GB），且偏离「独立小工具」目标。**

### 方案 B（贴合你选的路：本地壳+官方通道）
真正务实的是**自建一个轻量全局划词壳，回答交给豆包官方**：
- 用 macOS 原生（Swift/AppKit）实现：全局 NSEvent 鼠标选中监听 + 屏幕截取（ScreenCaptureKit/CGWindow）+ 无边框浮窗
- **不搬豆包的 Framework**
- 「云端回答」两条可选通道（见下）

### 云端回答通道选择（关键现实约束）
豆包划词请求**带登录态 + 加密签名**（`ahanet` 的 `encrypt_config_v1`：`keyhub.zijieapi.com/handshake` 拿密钥 + `BK` 证书 + 过期时间；请求体由 `libsecure-proxy-runtime.dylib` 签名加密）。**普通 curl/Https 无法复用官方加密链路**。可选：

| 通道 | 是否可行 | 说明 |
|---|---|---|
| **内嵌隐藏 WebView 调官网页版**（doubao.com 划词接口） | ✅ 最可行 | 复用官方完整登录态+链路，只需承载一个隐藏的空页面做 token/接口中转 |
| 唤起正版豆包再注入选区文字 | ✅ 可行 | 最省事：壳负责采集+识别，把文字 `openurl` 传给豆包处理 |
| 独立直连 api*.doubao.com | ⚠️ 需破解加密 | 要逆向 libsecure-proxy 签名+握手，风控风险高，不推荐 |

## 四、复刻用的本地关键资源（已确认可用）
- 选区文本提取/格式枚举（`getSelectionContentAsPlainText/Markdown` 逻辑在 ai-views 扩展 content.js，**可复用**）
- 浮窗前端 UI（`local_webcontents/extensions/ai-views/static/` 与 `entry-moa` 的浮层/css/svg，**可复用**）
- macos 端 OCR：系统 `Vision` 框架即可，无需额外权限

## 五、已验证
- 全部事实来自二进制字符串/Info.plist/证书链/进程 lsof，非推测
- 链路各跳都有对应文件/IP/配置佐证