using System.Diagnostics;
using System.Runtime.InteropServices;
using DouPard.Native;

namespace DouPard.Services;

public sealed class SelectionEventArgs : EventArgs
{
    public int ScreenX { get; init; }
    public int ScreenY { get; init; }
    public IntPtr SourceHwnd { get; init; }
    public string SourceProcessName { get; init; } = string.Empty;
    public string SourceDisplayName { get; init; } = string.Empty;
    public bool IsDoubleClick { get; init; }
}

/// <summary>
/// 全局低级鼠标钩子监听（WH_MOUSE_LL）—— 无需任何系统权限弹窗，捕获跨应用拖选与双击选词。
/// </summary>
public sealed class SelectionMonitor : IDisposable
{
    private IntPtr _hookId = IntPtr.Zero;
    private Win32.LowLevelMouseProc? _proc;

    private bool _isDragging;
    private Win32.POINT _downPt;
    private long _lastClickUpTick;
    private Win32.POINT _lastClickUpPt;
    private long _lastTriggerTick;
    private readonly uint _ownPid = (uint)Environment.ProcessId;

    public event EventHandler<SelectionEventArgs>? SelectionFinished;
    public event Action<int, int>? GlobalMouseDown;

    public void Start()
    {
        if (_hookId != IntPtr.Zero) return;
        _proc = HookCallback;
        using var curProcess = Process.GetCurrentProcess();
        using var curModule = curProcess.MainModule;
        _hookId = Win32.SetWindowsHookEx(
            Win32.WH_MOUSE_LL,
            _proc,
            Win32.GetModuleHandle(curModule?.ModuleName),
            0
        );
    }

    public void Stop()
    {
        if (_hookId != IntPtr.Zero)
        {
            Win32.UnhookWindowsHookEx(_hookId);
            _hookId = IntPtr.Zero;
        }
    }

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            int msg = wParam.ToInt32();
            var info = Marshal.PtrToStructure<Win32.MSLLHOOKSTRUCT>(lParam);

            if (msg == Win32.WM_LBUTTONDOWN || msg == Win32.WM_RBUTTONDOWN)
            {
                GlobalMouseDown?.Invoke(info.pt.X, info.pt.Y);
            }

            if (msg == Win32.WM_LBUTTONDOWN)
            {
                if (!IsPointInOwnProcess(info.pt))
                {
                    _isDragging = true;
                    _downPt = info.pt;
                }
                else
                {
                    _isDragging = false;
                }
            }
            else if (msg == Win32.WM_LBUTTONUP && _isDragging)
            {
                _isDragging = false;
                var upPt = info.pt;
                var now = Environment.TickCount64;

                double dx = upPt.X - _downPt.X;
                double dy = upPt.Y - _downPt.Y;
                double dist = Math.Sqrt(dx * dx + dy * dy);

                var dblTime = Math.Max(300u, Win32.GetDoubleClickTime());
                bool isDoubleClick =
                    (now - _lastClickUpTick) <= dblTime &&
                    Math.Abs(upPt.X - _lastClickUpPt.X) <= 6 &&
                    Math.Abs(upPt.Y - _lastClickUpPt.Y) <= 6;

                _lastClickUpTick = now;
                _lastClickUpPt = upPt;

                if ((dist > 10 || isDoubleClick) && (now - _lastTriggerTick) > 260)
                {
                    _lastTriggerTick = now;
                    var fg = Win32.GetForegroundWindow();
                    var (procName, displayName, pid) = Win32.GetWindowProcessInfo(fg);
                    if (pid != _ownPid)
                    {
                        var args = new SelectionEventArgs
                        {
                            ScreenX = upPt.X,
                            ScreenY = upPt.Y,
                            SourceHwnd = fg,
                            SourceProcessName = procName,
                            SourceDisplayName = displayName,
                            IsDoubleClick = isDoubleClick
                        };

                        // 延迟 75ms 让目标应用完成选区更新
                        _ = Task.Delay(75).ContinueWith(_ => SelectionFinished?.Invoke(this, args));
                    }
                }
            }
        }
        return Win32.CallNextHookEx(_hookId, nCode, wParam, lParam);
    }

    private bool IsPointInOwnProcess(Win32.POINT pt)
    {
        var hwnd = Win32.WindowFromPoint(pt);
        if (hwnd == IntPtr.Zero) return false;
        Win32.GetWindowThreadProcessId(hwnd, out uint pid);
        return pid == _ownPid;
    }

    public void Dispose() => Stop();
}
