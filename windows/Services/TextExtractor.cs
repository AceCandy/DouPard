using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using DouPard.Native;

namespace DouPard.Services;

/// <summary>
/// Windows 双级无感取词引擎：
/// 1) 优先通过 UI Automation TextPattern 直接读取选中文本（不碰剪贴板）；
/// 2) 兼容浏览器 / Electron / PDF 时自动备份剪贴板 → 模拟 Ctrl+C → 读取后恢复原剪贴板。
/// </summary>
public static class TextExtractor
{
    private const string SentinelPrefix = "__DOUPARD_PROBE_";

    public static async Task<string?> ExtractSelectedTextAsync(bool keepInClipboard)
    {
        // Tier 1: UI Automation (zero clipboard touch)
        var uiaText = TryReadViaUia();
        if (!string.IsNullOrWhiteSpace(uiaText))
        {
            if (keepInClipboard)
            {
                await RunOnStaAsync(() =>
                {
                    try { System.Windows.Clipboard.SetText(uiaText); } catch { }
                });
            }
            return uiaText.Trim();
        }

        // Tier 2: Safe Ctrl+C with clipboard backup & restore
        return await ReadViaClipboardCopyAsync(keepInClipboard);
    }

    private static string? TryReadViaUia()
    {
        try
        {
            var focused = AutomationElement.FocusedElement;
            if (focused == null) return null;

            if (focused.TryGetCurrentPattern(TextPattern.Pattern, out var patternObj) &&
                patternObj is TextPattern textPattern)
            {
                var ranges = textPattern.GetSelection();
                if (ranges != null && ranges.Length > 0)
                {
                    var text = ranges[0].GetText(8000);
                    if (!string.IsNullOrWhiteSpace(text))
                        return text;
                }
            }
        }
        catch
        {
            // 部分 Electron / 自定义渲染器不支持 UIA TextPattern，静默走 Tier 2
        }
        return null;
    }

    private static async Task<string?> ReadViaClipboardCopyAsync(bool keepInClipboard)
    {
        string? savedText = null;
        bool hadText = false;
        string sentinel = SentinelPrefix + Guid.NewGuid().ToString("N")[..8];

        await RunOnStaAsync(() =>
        {
            try
            {
                if (System.Windows.Clipboard.ContainsText())
                {
                    hadText = true;
                    savedText = System.Windows.Clipboard.GetText();
                }
                System.Windows.Clipboard.SetText(sentinel);
            }
            catch { }
        });

        Win32.SendCtrlKey(Win32.VK_C);
        await Task.Delay(110);

        string? copied = null;
        await RunOnStaAsync(() =>
        {
            try
            {
                if (System.Windows.Clipboard.ContainsText())
                {
                    var cur = System.Windows.Clipboard.GetText();
                    if (!string.IsNullOrWhiteSpace(cur) && cur != sentinel)
                    {
                        copied = cur;
                    }
                }
            }
            catch { }

            if (!keepInClipboard)
            {
                try
                {
                    if (hadText && savedText != null)
                        System.Windows.Clipboard.SetText(savedText);
                    else
                        System.Windows.Clipboard.Clear();
                }
                catch { }
            }
        });

        return copied?.Trim();
    }

    /// <summary>
    /// 将结果回填到原前台窗口（替换当前选中文本，或换行插入到选区下方）。
    /// </summary>
    public static async Task PasteIntoWindowAsync(IntPtr targetHwnd, string text, bool insertBelow)
    {
        string? savedText = null;
        bool hadText = false;

        await RunOnStaAsync(() =>
        {
            try
            {
                if (System.Windows.Clipboard.ContainsText())
                {
                    hadText = true;
                    savedText = System.Windows.Clipboard.GetText();
                }
                System.Windows.Clipboard.SetText(text);
            }
            catch { }
        });

        if (targetHwnd != IntPtr.Zero)
        {
            Win32.SetForegroundWindow(targetHwnd);
        }

        await Task.Delay(130);

        if (insertBelow)
        {
            Win32.SendSingleKey(Win32.VK_RIGHT);
            await Task.Delay(25);
            Win32.SendSingleKey(Win32.VK_RETURN);
            await Task.Delay(25);
        }

        Win32.SendCtrlKey(Win32.VK_V);
        await Task.Delay(240);

        await RunOnStaAsync(() =>
        {
            try
            {
                if (hadText && savedText != null)
                    System.Windows.Clipboard.SetText(savedText);
            }
            catch { }
        });
    }

    private static Task RunOnStaAsync(Action action)
    {
        var app = System.Windows.Application.Current;
        if (app == null)
        {
            action();
            return Task.CompletedTask;
        }
        return app.Dispatcher.InvokeAsync(action).Task;
    }
}
