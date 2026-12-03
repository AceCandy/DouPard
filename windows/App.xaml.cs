using System.Drawing;
using System.IO;
using System.Windows;
using DouPard.Models;
using DouPard.Services;
using DouPard.Views;
using WinForms = System.Windows.Forms;

namespace DouPard;

public partial class App : System.Windows.Application
{
    public static bool IsExiting { get; private set; }

    private Mutex? _singleInstanceMutex;
    private AppStore _store = null!;
    private DoubaoApiBridge _api = null!;
    private SelectionMonitor _monitor = null!;
    private SettingsWindow _settingsWindow = null!;
    private FloatingToolbarWindow _toolbarWindow = null!;
    private NativeResultWindow _resultWindow = null!;
    private QRLoginWindow? _qrWindow;
    private WinForms.NotifyIcon? _trayIcon;

    private bool _didAutoCheckIn;

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _singleInstanceMutex = new Mutex(true, "Local\\DouPard_SingleInstance_Mutex", out bool isNew);
        if (!isNew)
        {
            Shutdown();
            return;
        }

        _store = new AppStore();
        _api = new DoubaoApiBridge();
        _monitor = new SelectionMonitor();
        _settingsWindow = new SettingsWindow(_store);
        _toolbarWindow = new FloatingToolbarWindow();
        _resultWindow = new NativeResultWindow(_api);

        WireEvents();
        SetupTrayIcon();

        _monitor.Start();
        _store.Log("斗豹划词 (DouPard for Windows) 已启动");

        bool startMinimized = e.Args.Any(a => a.Equals("--minimized", StringComparison.OrdinalIgnoreCase));
        if (!startMinimized)
        {
            _settingsWindow.ShowAndActivate("selection");
        }

        await _api.BootstrapAsync();
    }

    private void WireEvents()
    {
        _api.LogMessage += msg => _store.Log(msg);
        _api.ReadyChanged += ready =>
        {
            Dispatcher.BeginInvoke(() => _store.EngineReady = ready);
            if (ready) _ = RefreshAccountAndMaybeCheckInAsync(true);
        };

        _resultWindow.LogMessage += msg => _store.Log(msg);
        _resultWindow.RequestLogin += () => Dispatcher.BeginInvoke(() =>
        {
            _settingsWindow.ShowAndActivate("account");
            OpenQRLogin();
        });

        _settingsWindow.StartQRLoginRequested += OpenQRLogin;
        _settingsWindow.RefreshAccountRequested += () => _ = RefreshAccountAndMaybeCheckInAsync(false);
        _settingsWindow.LogoutRequested += async () =>
        {
            await _api.LogoutAsync();
            Dispatcher.Invoke(() =>
            {
                _store.UserProfile = new DoubaoUserProfile();
                _store.CreditSummary = "—";
                _store.CheckedInToday = false;
                _store.CheckInStatusText = "未签到";
            });
        };
        _settingsWindow.CheckInRequested += () => _ = PerformCheckInAsync(silent: false);
        _settingsWindow.VerifyFallbackRequested += () =>
        {
            _api.OpenVerifyFallbackWindow(profile =>
            {
                _store.UserProfile = profile;
                _ = RefreshAccountAndMaybeCheckInAsync(true);
            });
        };
        _settingsWindow.PreviewSkillRequested += skill =>
        {
            var pt = WinForms.Cursor.Position;
            ExecuteSkill(skill, "你好", pt.X, pt.Y, IntPtr.Zero);
        };

        _toolbarWindow.SkillSelected += (skill, text) =>
        {
            var pt = WinForms.Cursor.Position;
            ExecuteSkill(skill, text, pt.X, pt.Y, _lastSourceHwnd);
        };
        _toolbarWindow.DisableForAppRequested += (proc, display) => _store.DisableApp(proc, display);
        _toolbarWindow.DisableGloballyRequested += () => _store.Enabled = false;
        _toolbarWindow.OpenSettingsRequested += () => _settingsWindow.ShowAndActivate("selection");

        _monitor.GlobalMouseDown += (x, y) =>
        {
            Dispatcher.BeginInvoke(() =>
            {
                if (_toolbarWindow.IsVisible && !_toolbarWindow.ContainsScreenPoint(x, y))
                    _toolbarWindow.HideToolbar();
                if (_resultWindow.IsVisible && !_resultWindow.IsPinned && !_resultWindow.ContainsScreenPoint(x, y))
                    _resultWindow.HidePopover();
            });
        };

        _monitor.SelectionFinished += async (_, ev) =>
        {
            await HandleSelectionAsync(ev);
        };
    }

    private IntPtr _lastSourceHwnd;

    private async Task HandleSelectionAsync(SelectionEventArgs ev)
    {
        if (!_store.Enabled) return;
        if (_store.IsAppDisabled(ev.SourceProcessName)) return;

        var text = await TextExtractor.ExtractSelectedTextAsync(_store.AutoCopy);
        if (string.IsNullOrWhiteSpace(text)) return;

        _lastSourceHwnd = ev.SourceHwnd;
        _store.Log($"捕获划选文本（{text.Length} 字）");

        await Dispatcher.InvokeAsync(() =>
        {
            _toolbarWindow.ShowAt(
                ev.ScreenX,
                ev.ScreenY,
                text,
                ev.SourceProcessName,
                ev.SourceDisplayName,
                _store.PrimaryToolbarSkills,
                _store.OverflowToolbarSkills,
                _store.ToolbarAppearance,
                _store.ToolbarAutoHideSeconds
            );
        });
    }

    private void ExecuteSkill(SelectionSkill skill, string text, int screenX, int screenY, IntPtr targetHwnd)
    {
        switch (skill.Behavior)
        {
            case SkillBehavior.Copy:
                try { System.Windows.Clipboard.SetText(text); } catch { }
                _store.Log($"已复制 {text.Length} 字");
                break;

            case SkillBehavior.Speak:
                _resultWindow.SpeakDirectly(text);
                _store.Log($"豆包朗读 {text.Length} 字");
                break;

            default:
                _resultWindow.Present(skill, text, screenX, screenY, targetHwnd);
                break;
        }
    }

    private void OpenQRLogin()
    {
        if (_qrWindow != null)
        {
            _qrWindow.Activate();
            return;
        }

        var win = new QRLoginWindow { Owner = _settingsWindow.IsVisible ? _settingsWindow : null };
        win.RefreshRequested += StartQRFlow;
        win.VerifyFallbackRequested += () =>
        {
            _api.OpenVerifyFallbackWindow(profile =>
            {
                _store.UserProfile = profile;
                _ = RefreshAccountAndMaybeCheckInAsync(true);
            });
        };
        win.Closed += (_, _) =>
        {
            _api.StopQRLogin();
            _qrWindow = null;
            _ = RefreshAccountAndMaybeCheckInAsync(true);
        };

        _qrWindow = win;
        win.Show();
        StartQRFlow();
    }

    private void StartQRFlow()
    {
        _api.StartQRLogin(
            onUpdate: update => _qrWindow?.ApplyUpdate(update),
            onLoggedIn: profile => Dispatcher.BeginInvoke(() =>
            {
                _store.UserProfile = profile;
                _qrWindow?.Close();
                _ = RefreshAccountAndMaybeCheckInAsync(true);
            })
        );
    }

    private async Task RefreshAccountAndMaybeCheckInAsync(bool triggerAutoCheckIn)
    {
        var profile = await _api.FetchAccountInfoAsync();
        await Dispatcher.InvokeAsync(() => _store.UserProfile = profile);

        if (profile.IsLoggedIn)
        {
            var (credit, checkedIn) = await _api.FetchCreditSummaryAsync();
            await Dispatcher.InvokeAsync(() =>
            {
                _store.CreditSummary = credit;
                if (checkedIn == true) _store.MarkCheckedInToday("今日已完成签到 ✓");
            });

            if (triggerAutoCheckIn && _store.AutoCheckInOnLaunch && !_store.CheckedInToday && !_didAutoCheckIn)
            {
                _didAutoCheckIn = true;
                await PerformCheckInAsync(silent: true);
            }
        }
        else
        {
            await Dispatcher.InvokeAsync(() => _store.CreditSummary = "—");
        }
    }

    private async Task PerformCheckInAsync(bool silent)
    {
        if (_store.IsCheckingIn) return;
        if (!_store.UserProfile.IsLoggedIn)
        {
            if (!silent) Dispatcher.Invoke(OpenQRLogin);
            return;
        }

        await Dispatcher.InvokeAsync(() => _store.IsCheckingIn = true);
        var res = await _api.PerformDailyCheckInAsync();
        await Dispatcher.InvokeAsync(() =>
        {
            _store.IsCheckingIn = false;
            if (res.Success)
            {
                _store.MarkCheckedInToday(res.Message);
                _store.Log($"豆包签到：{res.Message}");
            }
            else
            {
                _store.CheckInStatusText = res.Message;
                _store.Log($"豆包签到提示：{res.Message}");
            }
        });

        if (res.Success)
        {
            var (credit, _) = await _api.FetchCreditSummaryAsync();
            if (credit != "—")
                await Dispatcher.InvokeAsync(() => _store.CreditSummary = credit);
        }
    }

    private void SetupTrayIcon()
    {
        Icon? ico = null;
        try
        {
            var streamInfo = GetResourceStream(new Uri("pack://application:,,,/Assets/AppIcon.ico"));
            if (streamInfo != null) ico = new Icon(streamInfo.Stream);
        }
        catch { }

        var menu = new WinForms.ContextMenuStrip();
        menu.Opening += (_, _) => RebuildTrayMenu(menu);

        _trayIcon = new WinForms.NotifyIcon
        {
            Icon = ico ?? SystemIcons.Application,
            Text = "斗豹划词 (DouPard)",
            Visible = true,
            ContextMenuStrip = menu
        };
        _trayIcon.DoubleClick += (_, _) => Dispatcher.Invoke(() => _settingsWindow.ShowAndActivate("selection"));
    }

    private void RebuildTrayMenu(WinForms.ContextMenuStrip menu)
    {
        menu.Items.Clear();

        var accText = _store.UserProfile.IsLoggedIn
            ? $"{_store.UserProfile.Nickname} · {(_store.CheckedInToday ? "已签到" : "未签到")}"
            : "未登录豆包";
        var header = new WinForms.ToolStripMenuItem(accText) { Enabled = false };
        menu.Items.Add(header);
        menu.Items.Add(new WinForms.ToolStripSeparator());

        var toggle = new WinForms.ToolStripMenuItem(_store.Enabled ? "暂停 AI 划词" : "启用 AI 划词");
        toggle.Click += (_, _) => Dispatcher.Invoke(() => _store.Enabled = !_store.Enabled);
        menu.Items.Add(toggle);

        if (_store.UserProfile.IsLoggedIn)
        {
            var checkIn = new WinForms.ToolStripMenuItem(_store.CheckedInToday ? "重新检测签到" : "每日签到");
            checkIn.Click += (_, _) => _ = PerformCheckInAsync(silent: false);
            menu.Items.Add(checkIn);
        }
        else
        {
            var login = new WinForms.ToolStripMenuItem("扫码登录...");
            login.Click += (_, _) => Dispatcher.Invoke(() =>
            {
                _settingsWindow.ShowAndActivate("account");
                OpenQRLogin();
            });
            menu.Items.Add(login);
        }

        menu.Items.Add(new WinForms.ToolStripSeparator());

        var settings = new WinForms.ToolStripMenuItem("打开设置...");
        settings.Click += (_, _) => Dispatcher.Invoke(() => _settingsWindow.ShowAndActivate("selection"));
        menu.Items.Add(settings);

        var quit = new WinForms.ToolStripMenuItem("退出斗豹划词");
        quit.Click += (_, _) => ExitApp();
        menu.Items.Add(quit);
    }

    private void ExitApp()
    {
        IsExiting = true;
        _monitor.Dispose();
        _api.Dispose();
        if (_trayIcon != null)
        {
            _trayIcon.Visible = false;
            _trayIcon.Dispose();
        }
        _singleInstanceMutex?.ReleaseMutex();
        _singleInstanceMutex?.Dispose();
        Shutdown();
    }
}
