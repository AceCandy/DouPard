using System.Collections.Concurrent;
using System.IO;
using System.Text.Json;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using DouPard.Models;

namespace DouPard.Services;

public enum QRStatusKind
{
    Idle,
    Loading,
    Ready,
    Scanned,
    Confirmed,
    Expired,
    Failed
}

public sealed class QRLoginUpdate
{
    public QRStatusKind Kind { get; init; }
    public string Token { get; init; } = string.Empty;
    public string ImageBase64 { get; init; } = string.Empty;
    public string Message { get; init; } = string.Empty;
}

public sealed class StreamCallbacks
{
    public required Action<string> OnDelta { get; init; }
    public required Action<string?, string?, string?> OnMeta { get; init; }
    public required Action<string> OnComplete { get; init; }
    public required Action<int, string> OnError { get; init; }
}

/// <summary>
/// 后台静默豆包协议与签名传输引擎（基于 Windows 系统自带 WebView2）。
/// 界面层 100% 原生 WPF；本引擎仅维护不可见的 doubao.com 同源上下文，
/// 复用官方风控签名、持久化 Cookie、SSE 流式补全以及原版神经网络语音流（温柔桃子）。
/// </summary>
public sealed class DoubaoApiBridge : IDisposable
{
    private readonly Window _hiddenHost;
    private readonly WebView2 _webView;
    private Window? _fallbackWindow;

    private readonly TaskCompletionSource _readyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private TaskCompletionSource? _navTcs;
    private bool _isReady;

    private readonly ConcurrentDictionary<string, StreamCallbacks> _activeStreams = new();
    private readonly ConcurrentDictionary<string, string> _streamBuffers = new();
    private readonly ConcurrentDictionary<string, TaskCompletionSource<string?>> _pendingRpc = new();

    private CancellationTokenSource? _qrCts;
    private Action<bool>? _ttsPlayingChanged;

    public event Action<bool>? ReadyChanged;
    public event Action<string>? LogMessage;

    public bool IsReady => _isReady;

    public DoubaoApiBridge()
    {
        _webView = new WebView2();
        _hiddenHost = new Window
        {
            Width = 900,
            Height = 640,
            Left = -24000,
            Top = -24000,
            WindowStyle = WindowStyle.None,
            ShowInTaskbar = false,
            ShowActivated = false,
            AllowsTransparency = false,
            Opacity = 0.0,
            Content = _webView
        };
    }

    public async Task BootstrapAsync()
    {
        LogMessage?.Invoke("正在后台静默初始化豆包协议引擎...");
        try
        {
            _hiddenHost.Show();
            _hiddenHost.Hide();

            var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var userDataDir = Path.Combine(localAppData, "DouPard", "WebView2Data");
            Directory.CreateDirectory(userDataDir);

            var env = await CoreWebView2Environment.CreateAsync(null, userDataDir);
            await _webView.EnsureCoreWebView2Async(env);

            var core = _webView.CoreWebView2;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsWebMessageEnabled = true;

            core.WebMessageReceived += OnWebMessageReceived;
            core.NavigationCompleted += OnNavigationCompleted;

            core.Navigate("https://www.doubao.com/chat/");
        }
        catch (Exception ex)
        {
            LogMessage?.Invoke($"WebView2 初始化失败（请确认系统已安装 Edge WebView2 Runtime）：{ex.Message}");
        }
    }

    public async Task WaitUntilReadyAsync(double timeoutSeconds = 12.0)
    {
        if (_isReady) return;
        await Task.WhenAny(_readyTcs.Task, Task.Delay(TimeSpan.FromSeconds(timeoutSeconds)));
    }

    private async Task NavigateAndWaitAsync(string url, double timeoutSeconds = 9.0)
    {
        if (_webView.CoreWebView2 == null) return;
        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _navTcs = tcs;

        await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
        {
            _webView.CoreWebView2.Navigate(url);
        });

        await Task.WhenAny(tcs.Task, Task.Delay(TimeSpan.FromSeconds(timeoutSeconds)));
        await EnsureHelpersInstalledAsync();
    }

    private async void OnNavigationCompleted(object? sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        try
        {
            var src = _webView.CoreWebView2?.Source ?? string.Empty;
            if (!src.Contains("doubao.com", StringComparison.OrdinalIgnoreCase)) return;

            await Task.Delay(600);
            await EnsureHelpersInstalledAsync();

            _navTcs?.TrySetResult();
            _navTcs = null;

            if (!_isReady)
            {
                _isReady = true;
                _readyTcs.TrySetResult();
                ReadyChanged?.Invoke(true);
                LogMessage?.Invoke("豆包后台协议引擎已就绪");
            }
        }
        catch (Exception ex)
        {
            LogMessage?.Invoke($"协议引擎导航回调异常：{ex.Message}");
            _navTcs?.TrySetResult();
        }
    }

    private async Task EnsureHelpersInstalledAsync()
    {
        if (_webView.CoreWebView2 == null) return;
        await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
        {
            try
            {
                await _webView.CoreWebView2.ExecuteScriptAsync(BridgeHelperScript);
            }
            catch { }
        }).Task.Unwrap();
    }

    private async Task<JsonDocument?> CallFetchJsonAsync(string url, string method = "GET", object? body = null)
    {
        await WaitUntilReadyAsync();
        await EnsureHelpersInstalledAsync();
        if (_webView.CoreWebView2 == null) return null;

        var rpcId = Guid.NewGuid().ToString("N");
        var tcs = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        _pendingRpc[rpcId] = tcs;

        var bodyJson = body != null ? JsonSerializer.Serialize(body) : "";
        var jsCall = $"window.__DBRpcFetch({JsonSerializer.Serialize(rpcId)}, {JsonSerializer.Serialize(url)}, {JsonSerializer.Serialize(method)}, {JsonSerializer.Serialize(bodyJson)});";

        try
        {
            await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
            {
                await _webView.CoreWebView2.ExecuteScriptAsync(jsCall);
            }).Task.Unwrap();

            var completed = await Task.WhenAny(tcs.Task, Task.Delay(TimeSpan.FromSeconds(15)));
            if (completed != tcs.Task)
            {
                _pendingRpc.TryRemove(rpcId, out _);
                return null;
            }

            var raw = await tcs.Task;
            if (string.IsNullOrEmpty(raw)) return null;
            return JsonDocument.Parse(raw);
        }
        catch (Exception ex)
        {
            _pendingRpc.TryRemove(rpcId, out _);
            LogMessage?.Invoke($"接口调用失败：{ex.Message}");
            return null;
        }
    }

    // MARK: - 1. 账号信息查询
    public async Task<DoubaoUserProfile> FetchAccountInfoAsync()
    {
        const string url = "https://www.doubao.com/passport/account/info/v2/?aid=497858&account_sdk_source=web&device_platform=web&language=zh&sdk_version=2.2.11-doubao.0";
        using var doc = await CallFetchJsonAsync(url, "GET");
        if (doc == null) return new DoubaoUserProfile();

        if (!doc.RootElement.TryGetProperty("json", out var json) || json.ValueKind != JsonValueKind.Object)
            return new DoubaoUserProfile();
        if (!json.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object)
            return new DoubaoUserProfile();

        string uid = GetString(data, "user_id_str");
        if (string.IsNullOrEmpty(uid) && data.TryGetProperty("user_id", out var uidEl))
            uid = uidEl.ToString();

        if (string.IsNullOrEmpty(uid) || uid == "0")
            return new DoubaoUserProfile();

        var name = GetString(data, "name");
        if (string.IsNullOrEmpty(name)) name = GetString(data, "screen_name");
        if (string.IsNullOrEmpty(name)) name = "豆包用户";

        var avatar = GetString(data, "avatar_url");
        return new DoubaoUserProfile { UserId = uid, Nickname = name, AvatarUrl = avatar };
    }

    // MARK: - 2. 原生二维码扫码登录（复刻修复后的完整 SSO 导航 + 重试同步）
    public void StartQRLogin(Action<QRLoginUpdate> onUpdate, Action<DoubaoUserProfile> onLoggedIn)
    {
        StopQRLogin();
        var cts = new CancellationTokenSource();
        _qrCts = cts;
        onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Loading });

        _ = Task.Run(async () =>
        {
            var ct = cts.Token;
            try
            {
                await WaitUntilReadyAsync();
                if (ct.IsCancellationRequested) return;

                const string qrUrl = "https://www.doubao.com/passport/web/get_qrcode/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F";
                using var qrDoc = await CallFetchJsonAsync(qrUrl, "GET");
                if (ct.IsCancellationRequested) return;

                if (qrDoc == null ||
                    !qrDoc.RootElement.TryGetProperty("json", out var json) || json.ValueKind != JsonValueKind.Object ||
                    !json.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object ||
                    GetInt(data, "error_code", -1) != 0)
                {
                    onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Failed, Message = "获取登录二维码失败，请稍后重试" });
                    return;
                }

                var token = GetString(data, "token");
                var qrcode = GetString(data, "qrcode");
                if (string.IsNullOrEmpty(token) || string.IsNullOrEmpty(qrcode))
                {
                    onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Failed, Message = "二维码数据为空" });
                    return;
                }

                LogMessage?.Invoke("已获取豆包登录二维码，等待手机扫码...");
                onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Ready, Token = token, ImageBase64 = qrcode });

                for (int i = 0; i < 80; i++)
                {
                    await Task.Delay(1500, ct);
                    var checkUrl = $"https://www.doubao.com/passport/web/check_qrconnect/?aid=497858&account_sdk_source=web&language=zh&next=https%3A%2F%2Fwww.doubao.com%2Fchat%2F&token={Uri.EscapeDataString(token)}";
                    using var pollDoc = await CallFetchJsonAsync(checkUrl, "GET");
                    if (ct.IsCancellationRequested) return;
                    if (pollDoc == null ||
                        !pollDoc.RootElement.TryGetProperty("json", out var pJson) || pJson.ValueKind != JsonValueKind.Object ||
                        !pJson.TryGetProperty("data", out var pData) || pData.ValueKind != JsonValueKind.Object)
                    {
                        continue;
                    }

                    int pErr = GetInt(pData, "error_code", 0);
                    if (pErr != 0)
                    {
                        if (pErr == 2035 || pErr == 1105)
                        {
                            var desc = GetString(pData, "description");
                            onUpdate(new QRLoginUpdate
                            {
                                Kind = QRStatusKind.Failed,
                                Message = $"{(string.IsNullOrEmpty(desc) ? $"触发风控校验({pErr})" : desc)}，请点下方「安全验证」"
                            });
                            return;
                        }
                        continue;
                    }

                    var status = GetString(pData, "status").ToLowerInvariant();
                    switch (status)
                    {
                        case "scanned":
                            onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Scanned });
                            break;

                        case "confirmed":
                        case "login":
                            onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Confirmed });
                            LogMessage?.Invoke("扫码已确认，正在建立豆包登录态...");

                            var redirect = GetString(pData, "redirect_url");
                            if (!string.IsNullOrEmpty(redirect))
                            {
                                await NavigateAndWaitAsync(redirect, 8.0);
                            }

                            var curUrl = _webView.CoreWebView2?.Source ?? "";
                            if (!curUrl.Contains("www.doubao.com", StringComparison.OrdinalIgnoreCase))
                            {
                                await NavigateAndWaitAsync("https://www.doubao.com/chat/", 8.0);
                            }

                            for (int attempt = 1; attempt <= 8; attempt++)
                            {
                                if (ct.IsCancellationRequested) return;
                                var profile = await FetchAccountInfoAsync();
                                if (profile.IsLoggedIn)
                                {
                                    LogMessage?.Invoke($"豆包登录成功：{profile.Nickname}");
                                    onLoggedIn(profile);
                                    return;
                                }
                                if (attempt == 3)
                                    await NavigateAndWaitAsync("https://www.doubao.com/chat/", 8.0);
                                else
                                    await Task.Delay(750, ct);
                            }

                            onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Failed, Message = "登录态同步超时，请关闭后刷新账号" });
                            return;

                        case "expired":
                            onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Expired, Message = "二维码已过期，请刷新" });
                            return;

                        case "refused":
                            onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Expired, Message = "手机端已取消登录" });
                            return;
                    }
                }

                onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Expired, Message = "二维码已超时，请刷新" });
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                onUpdate(new QRLoginUpdate { Kind = QRStatusKind.Failed, Message = ex.Message });
            }
        });
    }

    public void StopQRLogin()
    {
        try { _qrCts?.Cancel(); } catch { }
        _qrCts?.Dispose();
        _qrCts = null;
    }

    public async Task LogoutAsync()
    {
        _ = await CallFetchJsonAsync("https://www.doubao.com/passport/web/logout/?aid=497858&account_sdk_source=web", "GET");
        if (_webView.CoreWebView2 != null)
        {
            await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
            {
                _webView.CoreWebView2.CookieManager.DeleteAllCookies();
                _webView.CoreWebView2.Navigate("https://www.doubao.com/chat/");
            });
        }
        LogMessage?.Invoke("已退出豆包账号并清理本地会话");
    }

    public void OpenVerifyFallbackWindow(Action<DoubaoUserProfile> onDone)
    {
        System.Windows.Application.Current.Dispatcher.Invoke(() =>
        {
            if (_fallbackWindow != null)
            {
                _fallbackWindow.Activate();
                return;
            }

            _hiddenHost.Content = null;
            var win = new Window
            {
                Title = "豆包安全验证",
                Width = 460,
                Height = 620,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Content = _webView
            };
            win.Closed += (_, _) => ReattachToHiddenHost();
            _fallbackWindow = win;
            win.Show();
            win.Activate();

            _ = Task.Run(async () =>
            {
                for (int i = 0; i < 90; i++)
                {
                    await Task.Delay(2000);
                    if (_fallbackWindow == null) return;
                    var profile = await FetchAccountInfoAsync();
                    if (profile.IsLoggedIn)
                    {
                        await System.Windows.Application.Current.Dispatcher.InvokeAsync(() =>
                        {
                            _fallbackWindow?.Close();
                            onDone(profile);
                        });
                        return;
                    }
                }
            });
        });
    }

    private void ReattachToHiddenHost()
    {
        if (_fallbackWindow != null)
        {
            _fallbackWindow.Content = null;
            _fallbackWindow = null;
        }
        if (_hiddenHost.Content == null)
        {
            _hiddenHost.Content = _webView;
        }
    }

    // MARK: - 3. 每日签到与额度查询
    public async Task<(string CreditText, bool? CheckedIn)> FetchCreditSummaryAsync()
    {
        const string url = "https://www.doubao.com/commerce/benefit_supply/credit/get_credit_num_optional_tasks?aid=497858&device_platform=web&language=zh";
        using var doc = await CallFetchJsonAsync(url, "POST", new { need_tasks = true });
        if (doc == null ||
            !doc.RootElement.TryGetProperty("json", out var json) || json.ValueKind != JsonValueKind.Object ||
            !json.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object)
        {
            return ("—", null);
        }

        string creditText = "—";
        if (data.TryGetProperty("credit_info", out var info) && info.ValueKind == JsonValueKind.Object)
        {
            foreach (var key in new[] { "total_credit", "remain_credit", "credit_num", "available_credit" })
            {
                if (info.TryGetProperty(key, out var val) && val.ValueKind != JsonValueKind.Null)
                {
                    creditText = val.ToString();
                    break;
                }
            }
        }

        bool? checkedIn = null;
        if (data.TryGetProperty("optional_tasks", out var tasks) && tasks.ValueKind == JsonValueKind.Array)
        {
            foreach (var t in tasks.EnumerateArray())
            {
                var combined = GetString(t, "task_key") + GetString(t, "title");
                if (combined.Contains("checkin", StringComparison.OrdinalIgnoreCase) || combined.Contains("签到"))
                {
                    int st = GetInt(t, "status", -1);
                    if (st >= 0) checkedIn = (st == 2 || st == 3);
                }
            }
        }

        return (creditText, checkedIn);
    }

    public async Task<DoubaoCheckInResult> PerformDailyCheckInAsync()
    {
        const string commonQuery = "aid=497858&device_platform=web&language=zh&version_code=20800";
        var checkInUrl = $"https://www.doubao.com/alice/ug/campaign/landing/checkin?{commonQuery}";
        string lastMsg = string.Empty;

        foreach (var scene in new[] { "pc_landing", "pc_sidebar", "desktop", "" })
        {
            using var doc = await CallFetchJsonAsync(checkInUrl, "POST", new { scene, biz_params = new { } });
            if (doc == null || !doc.RootElement.TryGetProperty("json", out var json) || json.ValueKind != JsonValueKind.Object)
                continue;

            int code = GetInt(json, "code", GetInt(json, "status_code", -1));
            var msg = GetString(json, "msg");
            if (string.IsNullOrEmpty(msg)) msg = GetString(json, "message");
            lastMsg = msg;

            if (code == 710012001 || msg.Contains("登录"))
                return new DoubaoCheckInResult { Success = false, Message = "请先登录豆包账号" };

            if (code == 0)
                return new DoubaoCheckInResult { Success = true, AlreadyCheckedIn = false, Message = "今日签到成功 ✓" };

            if (msg.Contains("已签到") || msg.Contains("重复") || msg.Contains("already", StringComparison.OrdinalIgnoreCase))
                return new DoubaoCheckInResult { Success = true, AlreadyCheckedIn = true, Message = "今日已完成签到 ✓" };
        }

        // 兜底检查活动列表并领取
        var listUrl = $"https://www.doubao.com/alice/ug/campaign/list/?{commonQuery}";
        using var listDoc = await CallFetchJsonAsync(listUrl, "POST", new { scene = "pc_sidebar" });
        if (listDoc != null &&
            listDoc.RootElement.TryGetProperty("json", out var lJson) && lJson.ValueKind == JsonValueKind.Object &&
            lJson.TryGetProperty("data", out var lData) && lData.ValueKind == JsonValueKind.Object &&
            lData.TryGetProperty("campaigns", out var campaigns) && campaigns.ValueKind == JsonValueKind.Array)
        {
            var groupCode = GetString(lData, "campaign_group_code");
            foreach (var item in campaigns.EnumerateArray())
            {
                var title = GetString(item, "title");
                var itemCode = GetString(item, "campaign_item_code");
                if (string.IsNullOrEmpty(itemCode)) itemCode = GetString(item, "campaign_code");
                var taskId = GetString(item, "task_id");

                if (title.Contains("签到") || itemCode.Contains("checkin", StringComparison.OrdinalIgnoreCase) || itemCode.Contains("signin", StringComparison.OrdinalIgnoreCase))
                {
                    var claimUrl = $"https://www.doubao.com/alice/ug/campaign/item/reward/claim/?{commonQuery}";
                    using var claimDoc = await CallFetchJsonAsync(claimUrl, "POST", new
                    {
                        task_id = taskId,
                        campaign_group_code = groupCode,
                        campaign_item_code = itemCode
                    });
                    if (claimDoc != null && claimDoc.RootElement.TryGetProperty("json", out var cJson) && cJson.ValueKind == JsonValueKind.Object)
                    {
                        int cCode = GetInt(cJson, "code", -1);
                        var cMsg = GetString(cJson, "msg");
                        if (cCode == 0)
                            return new DoubaoCheckInResult { Success = true, Message = "每日签到奖励领取成功 ✓" };
                        if (cMsg.Contains("已"))
                            return new DoubaoCheckInResult { Success = true, AlreadyCheckedIn = true, Message = "今日已完成签到 ✓" };
                    }
                }
            }
        }

        return new DoubaoCheckInResult
        {
            Success = false,
            Message = string.IsNullOrEmpty(lastMsg) ? "当前账号暂无可签到活动" : lastMsg
        };
    }

    // MARK: - 4. 快速翻译与 SSE 流式对话
    public async Task<(string? Text, string? Error)> QuickTranslateAsync(string text, int targetLangCode = 1)
    {
        const string url = "https://www.doubao.com/samantha/plugin/translate?aid=582478&version_code=20800&device_platform=web&language=zh";
        using var doc = await CallFetchJsonAsync(url, "POST", new
        {
            raw_text = text,
            target_lang = targetLangCode,
            source_lang = 0
        });
        if (doc == null || !doc.RootElement.TryGetProperty("json", out var json) || json.ValueKind != JsonValueKind.Object)
            return (null, "网络请求失败");

        int code = GetInt(json, "code", -1);
        if (code == 0 && json.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Object)
        {
            foreach (var key in new[] { "translated_text", "target_text", "result" })
            {
                var v = GetString(data, key);
                if (!string.IsNullOrEmpty(v)) return (v, null);
            }
        }

        var msg = GetString(json, "msg");
        if (string.IsNullOrEmpty(msg)) msg = GetString(json, "message");
        return (null, string.IsNullOrEmpty(msg) ? $"翻译接口错误({code})" : msg);
    }

    public void StartStreamCompletion(string requestId, string prompt, string? conversationId, string? sectionId, StreamCallbacks callbacks)
    {
        _activeStreams[requestId] = callbacks;
        _streamBuffers[requestId] = string.Empty;

        _ = Task.Run(async () =>
        {
            await WaitUntilReadyAsync();
            await EnsureHelpersInstalledAsync();
            if (_webView.CoreWebView2 == null)
            {
                if (_activeStreams.TryRemove(requestId, out var cb))
                    cb.OnError(-1, "后台协议引擎未就绪");
                return;
            }

            var jsCall = $"window.__DBStartStream({JsonSerializer.Serialize(requestId)}, {JsonSerializer.Serialize(prompt)}, {JsonSerializer.Serialize(conversationId ?? "0")}, {JsonSerializer.Serialize(sectionId ?? "0")});";
            try
            {
                await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
                {
                    await _webView.CoreWebView2.ExecuteScriptAsync(jsCall);
                }).Task.Unwrap();
            }
            catch (Exception ex)
            {
                if (_activeStreams.TryRemove(requestId, out var cb))
                {
                    _streamBuffers.TryRemove(requestId, out _);
                    cb.OnError(-1, $"启动流式请求失败：{ex.Message}");
                }
            }
        });
    }

    public void AbortStream(string requestId)
    {
        _activeStreams.TryRemove(requestId, out _);
        _streamBuffers.TryRemove(requestId, out _);
        if (_webView.CoreWebView2 == null) return;
        System.Windows.Application.Current.Dispatcher.BeginInvoke(() =>
        {
            _ = _webView.CoreWebView2.ExecuteScriptAsync($"window.__DBAbortStream && window.__DBAbortStream({JsonSerializer.Serialize(requestId)});");
        });
    }

    // MARK: - 5. 原版豆包神经网络语音朗读（温柔桃子 WebSocket AAC 队列流式播放）
    public void StartSpeak(string text, Action<bool> onPlayingChanged)
    {
        _ttsPlayingChanged = onPlayingChanged;
        onPlayingChanged(true);

        _ = Task.Run(async () =>
        {
            await WaitUntilReadyAsync();
            await EnsureHelpersInstalledAsync();
            if (_webView.CoreWebView2 == null)
            {
                onPlayingChanged(false);
                return;
            }
            var jsCall = $"window.__DBPlayDoubaoTTS({JsonSerializer.Serialize(text)}, 'zh_female_taozi_conversation_v4_wvae_bigtts');";
            await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
            {
                try { await _webView.CoreWebView2.ExecuteScriptAsync(jsCall); }
                catch { onPlayingChanged(false); }
            }).Task.Unwrap();
        });
    }

    public void StopSpeak()
    {
        _ttsPlayingChanged?.Invoke(false);
        if (_webView.CoreWebView2 == null) return;
        System.Windows.Application.Current.Dispatcher.BeginInvoke(() =>
        {
            _ = _webView.CoreWebView2.ExecuteScriptAsync("window.__DBStopDoubaoTTS && window.__DBStopDoubaoTTS();");
        });
    }

    // MARK: - WebMessage 分发
    private void OnWebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            var raw = e.WebMessageAsJson;
            using var doc = JsonDocument.Parse(raw);
            var root = doc.RootElement;
            var type = GetString(root, "type");

            if (type == "rpc_result")
            {
                var rpcId = GetString(root, "rpcId");
                var payload = GetString(root, "payload");
                if (_pendingRpc.TryRemove(rpcId, out var tcs))
                    tcs.TrySetResult(payload);
                return;
            }

            if (type == "tts_state")
            {
                bool playing = root.TryGetProperty("playing", out var p) && p.ValueKind == JsonValueKind.True;
                _ttsPlayingChanged?.Invoke(playing);
                return;
            }

            var reqId = GetString(root, "reqId");
            if (string.IsNullOrEmpty(reqId) || !_activeStreams.TryGetValue(reqId, out var cb))
                return;

            switch (type)
            {
                case "meta":
                    var cid = GetString(root, "conversationId");
                    var sid = GetString(root, "sectionId");
                    var mid = GetString(root, "messageId");
                    cb.OnMeta(
                        string.IsNullOrEmpty(cid) ? null : cid,
                        string.IsNullOrEmpty(sid) ? null : sid,
                        string.IsNullOrEmpty(mid) ? null : mid
                    );
                    break;

                case "delta":
                    var delta = GetString(root, "text");
                    if (!string.IsNullOrEmpty(delta))
                    {
                        _streamBuffers.AddOrUpdate(reqId, delta, (_, old) => old + delta);
                        cb.OnDelta(delta);
                    }
                    break;

                case "done":
                    _activeStreams.TryRemove(reqId, out _);
                    _streamBuffers.TryRemove(reqId, out var full);
                    cb.OnComplete(full ?? string.Empty);
                    break;

                case "error":
                    int code = GetInt(root, "code", -1);
                    var msg = GetString(root, "message");
                    _activeStreams.TryRemove(reqId, out _);
                    _streamBuffers.TryRemove(reqId, out _);
                    cb.OnError(code, string.IsNullOrEmpty(msg) ? "未知错误" : msg);
                    break;
            }
        }
        catch { }
    }

    private static string GetString(JsonElement obj, string prop)
    {
        if (obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(prop, out var el) && el.ValueKind == JsonValueKind.String)
            return el.GetString() ?? string.Empty;
        return string.Empty;
    }

    private static int GetInt(JsonElement obj, string prop, int fallback)
    {
        if (obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(prop, out var el))
        {
            if (el.ValueKind == JsonValueKind.Number && el.TryGetInt32(out var v)) return v;
            if (el.ValueKind == JsonValueKind.String && int.TryParse(el.GetString(), out var sv)) return sv;
        }
        return fallback;
    }

    public void Dispose()
    {
        StopQRLogin();
        StopSpeak();
        try { _fallbackWindow?.Close(); } catch { }
        try { _hiddenHost.Close(); } catch { }
    }

    // ── 同源桥接脚本（与 macOS 版共享协议：fetch JSON / SSE completion / 原版 WebSocket 神经网络 TTS）──
    private const string BridgeHelperScript = """
    (() => {
      if (window.__DBWinBridgeInstalled) return true;
      window.__DBWinBridgeInstalled = true;
      window.__DBStreamControllers = {};

      function postMsg(obj) {
        try { window.chrome.webview.postMessage(obj); } catch (_) {}
      }

      function getCookie(name) {
        const parts = (document.cookie || '').split(';');
        for (const p of parts) {
          const idx = p.indexOf('=');
          if (idx > 0 && p.slice(0, idx).trim() === name) {
            return decodeURIComponent(p.slice(idx + 1).trim());
          }
        }
        return '';
      }

      window.__DBRpcFetch = async (rpcId, url, method, bodyJsonStr) => {
        try {
          const headers = { 'Accept': 'application/json, text/plain, */*' };
          const csrf = getCookie('passport_csrf_token') || getCookie('passport_csrf_token_default') || '';
          if (csrf && url.includes('/passport/')) {
            headers['x-tt-passport-csrf-token'] = csrf;
          }
          const opts = { method: method || 'GET', credentials: 'include', headers };
          if (bodyJsonStr && method !== 'GET') {
            headers['Content-Type'] = 'application/json';
            opts.body = bodyJsonStr;
          }
          const resp = await fetch(url, opts);
          const text = await resp.text();
          let parsed = null;
          try { parsed = JSON.parse(text); } catch (_) {}
          postMsg({ type: 'rpc_result', rpcId, payload: JSON.stringify({ status: resp.status, json: parsed, raw: text }) });
        } catch (e) {
          postMsg({ type: 'rpc_result', rpcId, payload: JSON.stringify({ status: 0, json: null, error: String((e && e.message) || e) }) });
        }
      };

      window.__DBAbortStream = (reqId) => {
        const ctrl = window.__DBStreamControllers[reqId];
        if (ctrl) {
          try { ctrl.abort(); } catch (_) {}
          delete window.__DBStreamControllers[reqId];
        }
      };

      function extractTextFromEventData(eventType, rawData) {
        if (!rawData) return { delta: '', meta: null, err: null, fin: false };
        let obj = rawData;
        if (typeof obj === 'string') {
          try { obj = JSON.parse(obj); } catch (_) { return { delta: '', meta: null, err: null, fin: false }; }
        }
        if (eventType === 2003) return { delta: '', meta: null, err: null, fin: true };
        if (eventType === 2005) {
          const msg = (obj.error_detail && obj.error_detail.message) || obj.message || obj.msg || '豆包服务返回错误';
          const code = (obj.error_detail && obj.error_detail.code) || obj.code || -1;
          return { delta: '', meta: null, err: { code, message: String(msg) }, fin: false };
        }
        let meta = null;
        if (obj.conversation_id || obj.section_id || obj.message_id) {
          meta = {
            conversation_id: obj.conversation_id ? String(obj.conversation_id) : null,
            section_id: obj.section_id ? String(obj.section_id) : null,
            message_id: obj.message_id ? String(obj.message_id) : null
          };
        }
        if (obj.message && typeof obj.message.content === 'string') {
          const ct = obj.message.content_type;
          if (ct === undefined || ct === 2001 || ct === 2008 || ct === 2011 || ct === 1 || ct === 10000) {
            try {
              const inner = JSON.parse(obj.message.content);
              if (typeof inner.text === 'string' && inner.text.length > 0)
                return { delta: inner.text, meta, err: null, fin: !!obj.is_finish };
              if (inner.text_block && typeof inner.text_block.text === 'string')
                return { delta: inner.text_block.text, meta, err: null, fin: !!obj.is_finish };
            } catch (_) {
              if (obj.message.content.length > 0 && !obj.message.content.startsWith('{'))
                return { delta: obj.message.content, meta, err: null, fin: !!obj.is_finish };
            }
          }
        }
        if (Array.isArray(obj.blocks)) {
          let piece = '';
          for (const b of obj.blocks) {
            if (!b) continue;
            let c = b.content;
            if (typeof c === 'string') { try { c = JSON.parse(c); } catch (_) {} }
            if (c && typeof c.text === 'string') piece += c.text;
            else if (c && c.text_block && typeof c.text_block.text === 'string') piece += c.text_block.text;
          }
          if (piece) return { delta: piece, meta, err: null, fin: false };
        }
        if (Array.isArray(obj.patch_op)) {
          let piece = '';
          for (const op of obj.patch_op) {
            const pv = op && op.patch_value;
            if (pv && Array.isArray(pv.content_block)) {
              for (const blk of pv.content_block) {
                if (blk && blk.content && blk.content.text_block && typeof blk.content.text_block.text === 'string')
                  piece += blk.content.text_block.text;
              }
            }
          }
          if (piece) return { delta: piece, meta, err: null, fin: false };
        }
        return { delta: '', meta, err: null, fin: !!obj.is_finish };
      }

      window.__DBStartStream = async (reqId, promptText, conversationId, sectionId) => {
        window.__DBAbortStream(reqId);
        const ctrl = new AbortController();
        window.__DBStreamControllers[reqId] = ctrl;
        try {
          const localMsgId = (crypto && crypto.randomUUID) ? crypto.randomUUID() : ('lm_' + Date.now());
          const hasConv = !!(conversationId && conversationId !== '0');
          const localConvId = hasConv ? conversationId : ('local_' + Date.now() + Math.floor(Math.random() * 10000));
          const params = new URLSearchParams({
            aid: '497858', device_platform: 'web', language: 'zh', pkg_type: 'release_version',
            real_aid: '497858', region: 'CN', samantha_web: '1', sys_region: 'CN',
            'use-olympus-account': '1', version_code: '20800'
          });
          const body = {
            messages: [{ content: JSON.stringify({ text: promptText }), content_type: 2001, attachments: [], references: [] }],
            completion_option: {
              is_regen: false, with_suggest: false, need_create_conversation: !hasConv,
              launch_stage: 1, is_replace: false, is_delete: false, message_from: 0, event_id: '0'
            },
            conversation_id: hasConv ? conversationId : '0',
            local_conversation_id: localConvId,
            local_message_id: localMsgId
          };
          if (hasConv && sectionId && sectionId !== '0') body.section_id = sectionId;

          const resp = await fetch('https://www.doubao.com/samantha/chat/completion?' + params.toString(), {
            method: 'POST', credentials: 'include', signal: ctrl.signal,
            headers: { 'Content-Type': 'application/json', 'Accept': 'text/event-stream', 'Agw-Js-Conv': 'str' },
            body: JSON.stringify(body)
          });

          const ctype = (resp.headers.get('content-type') || '').toLowerCase();
          if (!resp.ok || ctype.includes('application/json')) {
            const txt = await resp.text();
            let code = resp.status, msg = txt.slice(0, 200);
            try { const j = JSON.parse(txt); code = j.code || code; msg = j.msg || j.message || msg; } catch (_) {}
            postMsg({ type: 'error', reqId, code, message: String(msg) });
            return;
          }

          const reader = resp.body.getReader();
          const decoder = new TextDecoder('utf-8');
          let buffer = '', gotAny = false;
          while (true) {
            const { value, done } = await reader.read();
            if (done) break;
            buffer += decoder.decode(value, { stream: true });
            const lines = buffer.split(/\r?\n/);
            buffer = lines.pop() || '';
            for (const rawLine of lines) {
              const line = rawLine.trim();
              if (!line.startsWith('data:')) continue;
              const payloadStr = line.slice(5).trim();
              if (!payloadStr || payloadStr === '[DONE]') continue;
              try {
                const frame = JSON.parse(payloadStr);
                const parsed = extractTextFromEventData(frame.event_type, frame.event_data);
                if (parsed.meta) {
                  postMsg({
                    type: 'meta', reqId,
                    conversationId: parsed.meta.conversation_id || '',
                    sectionId: parsed.meta.section_id || '',
                    messageId: parsed.meta.message_id || ''
                  });
                }
                if (parsed.err) {
                  postMsg({ type: 'error', reqId, code: parsed.err.code, message: parsed.err.message });
                  return;
                }
                if (parsed.delta) {
                  gotAny = true;
                  postMsg({ type: 'delta', reqId, text: parsed.delta });
                }
                if (parsed.fin && frame.event_type === 2003) {
                  postMsg({ type: 'done', reqId });
                  return;
                }
              } catch (_) {}
            }
          }
          if (!gotAny) postMsg({ type: 'error', reqId, code: -2, message: '未收到回复内容，请检查豆包登录状态' });
          else postMsg({ type: 'done', reqId });
        } catch (e) {
          if (e && e.name === 'AbortError') return;
          postMsg({ type: 'error', reqId, code: -1, message: String((e && e.message) || e) });
        } finally {
          delete window.__DBStreamControllers[reqId];
        }
      };

      // 原版豆包神经网络语音流（温柔桃子 AAC 逐句队列播放 + 系统语音兜底）
      let ttsWs = null;
      let ttsQueue = [];
      let ttsAudio = null;
      let ttsStreamDone = false;
      let ttsGotAudio = false;

      function playNextTts() {
        if (!ttsQueue.length) {
          ttsAudio = null;
          if (ttsStreamDone) postMsg({ type: 'tts_state', playing: false });
          return;
        }
        const blobUrl = ttsQueue.shift();
        const audio = new Audio(blobUrl);
        ttsAudio = audio;
        audio.onended = () => { URL.revokeObjectURL(blobUrl); playNextTts(); };
        audio.onerror = () => { URL.revokeObjectURL(blobUrl); playNextTts(); };
        audio.play().catch(() => { URL.revokeObjectURL(blobUrl); playNextTts(); });
      }

      function fallbackSpeech(text) {
        try {
          window.speechSynthesis.cancel();
          const u = new SpeechSynthesisUtterance(text);
          u.lang = 'zh-CN';
          u.onend = () => postMsg({ type: 'tts_state', playing: false });
          u.onerror = () => postMsg({ type: 'tts_state', playing: false });
          window.speechSynthesis.speak(u);
        } catch (_) {
          postMsg({ type: 'tts_state', playing: false });
        }
      }

      window.__DBStopDoubaoTTS = () => {
        if (ttsWs) { try { ttsWs.close(); } catch (_) {} ttsWs = null; }
        if (ttsAudio) { try { ttsAudio.pause(); } catch (_) {} ttsAudio = null; }
        while (ttsQueue.length) { try { URL.revokeObjectURL(ttsQueue.shift()); } catch (_) {} }
        try { window.speechSynthesis.cancel(); } catch (_) {}
        ttsStreamDone = true;
        postMsg({ type: 'tts_state', playing: false });
      };

      window.__DBPlayDoubaoTTS = (text, speakerId) => {
        window.__DBStopDoubaoTTS();
        const clean = String(text || '').trim();
        if (!clean) { postMsg({ type: 'tts_state', playing: false }); return; }

        ttsStreamDone = false;
        ttsGotAudio = false;
        let chunks = [];

        function flush() {
          if (!chunks.length) return;
          const blob = new Blob(chunks, { type: 'audio/aac' });
          chunks = [];
          if (blob.size > 0) {
            ttsGotAudio = true;
            ttsQueue.push(URL.createObjectURL(blob));
            if (!ttsAudio) playNextTts();
          }
        }

        const params = new URLSearchParams({
          speaker: speakerId || 'zh_female_taozi_conversation_v4_wvae_bigtts',
          format: 'aac', speech_rate: '0', pitch: '0',
          aid: '497858', device_platform: 'web', language: 'zh',
          version_code: '20800', samantha_web: '1', 'use-olympus-account': '1',
          region: 'CN', sys_region: 'CN'
        });

        try {
          ttsWs = new WebSocket('wss://ws-samantha.doubao.com/samantha/audio/tts?' + params.toString());
          ttsWs.binaryType = 'arraybuffer';
        } catch (_) {
          fallbackSpeech(clean);
          return;
        }

        ttsWs.onopen = () => {
          postMsg({ type: 'tts_state', playing: true });
          ttsWs.send(JSON.stringify({ event: 'text', text: clean }));
          ttsWs.send(JSON.stringify({ event: 'finish' }));
        };
        ttsWs.onmessage = (ev) => {
          if (typeof ev.data === 'string') {
            try {
              const obj = JSON.parse(ev.data);
              if (obj.event === 'sentence_end') flush();
              else if (obj.event === 'finish') {
                flush();
                ttsStreamDone = true;
                try { ttsWs && ttsWs.close(); } catch (_) {}
                if (!ttsAudio && !ttsQueue.length) postMsg({ type: 'tts_state', playing: false });
              } else if (obj.code && obj.code !== 0) {
                try { ttsWs && ttsWs.close(); } catch (_) {}
                if (!ttsGotAudio) fallbackSpeech(clean);
              }
            } catch (_) {}
          } else if (ev.data instanceof ArrayBuffer) {
            chunks.push(ev.data);
          }
        };
        ttsWs.onerror = () => { if (!ttsGotAudio) fallbackSpeech(clean); };
        ttsWs.onclose = () => {
          flush();
          ttsStreamDone = true;
          if (!ttsGotAudio) fallbackSpeech(clean);
          else if (!ttsAudio && !ttsQueue.length) postMsg({ type: 'tts_state', playing: false });
        };
      };

      return true;
    })();
    """;
}
