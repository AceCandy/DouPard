using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using DouPard.Models;
using OpenFileDialog = Microsoft.Win32.OpenFileDialog;

namespace DouPard.Views;

public partial class SettingsWindow : Window
{
    private readonly AppStore _store;
    private string _currentTab = "selection";
    private bool _syncingUi;

    // 拖拽排序状态
    private System.Windows.Point _dragStartPoint;
    private string? _draggingSkillId;

    public event Action? StartQRLoginRequested;
    public event Action? RefreshAccountRequested;
    public event Action? LogoutRequested;
    public event Action? CheckInRequested;
    public event Action? VerifyFallbackRequested;
    public event Action<SelectionSkill>? PreviewSkillRequested;

    public SettingsWindow(AppStore store)
    {
        _store = store;
        InitializeComponent();

        _store.PropertyChanged += (_, _) => Dispatcher.BeginInvoke(RefreshAll);
        _store.Skills.CollectionChanged += (_, _) => Dispatcher.BeginInvoke(RefreshSkillViews);
        _store.DisabledApps.CollectionChanged += (_, _) => Dispatcher.BeginInvoke(RefreshDisabledApps);
        _store.LogLines.CollectionChanged += (_, _) => Dispatcher.BeginInvoke(RefreshLogs);

        SwitchTab("selection");
        RefreshAll();
    }

    public void ShowAndActivate(string? tab = null)
    {
        if (!string.IsNullOrEmpty(tab)) SwitchTab(tab);
        RefreshAll();
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    private void Window_Closing(object sender, CancelEventArgs e)
    {
        // 点击关闭按钮仅隐藏到系统托盘，保持后台划词常驻
        if (!App.IsExiting)
        {
            e.Cancel = true;
            Hide();
        }
    }

    private void Nav_Click(object sender, RoutedEventArgs e)
    {
        if (sender is System.Windows.Controls.Button btn && btn.Tag is string tab)
            SwitchTab(tab);
    }

    private void SidebarAccount_Click(object sender, RoutedEventArgs e)
    {
        SwitchTab("account");
        if (!_store.UserProfile.IsLoggedIn)
            StartQRLoginRequested?.Invoke();
    }

    private void SwitchTab(string tab)
    {
        _currentTab = tab;
        PageSelection.Visibility = tab == "selection" ? Visibility.Visible : Visibility.Collapsed;
        PageSkills.Visibility = tab == "skills" ? Visibility.Visible : Visibility.Collapsed;
        PageAccount.Visibility = tab == "account" ? Visibility.Visible : Visibility.Collapsed;
        PageGeneral.Visibility = tab == "general" ? Visibility.Visible : Visibility.Collapsed;

        UpdateNavHighlight(NavSelection, tab == "selection");
        UpdateNavHighlight(NavSkills, tab == "skills");
        UpdateNavHighlight(NavAccount, tab == "account");
        UpdateNavHighlight(NavGeneral, tab == "general");
    }

    private static void UpdateNavHighlight(System.Windows.Controls.Button btn, bool active)
    {
        btn.Background = active
            ? new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x12, 0x00, 0x00, 0x00))
            : System.Windows.Media.Brushes.Transparent;
        btn.Foreground = active
            ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29))
            : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x64, 0x6A, 0x73));
        btn.FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal;
    }

    public void RefreshAll()
    {
        _syncingUi = true;
        try
        {
            ToggleEnabled.IsChecked = _store.Enabled;
            ToggleAutoCopy.IsChecked = _store.AutoCopy;
            ToggleAutoCheckIn.IsChecked = _store.AutoCheckInOnLaunch;
            ToggleStartup.IsChecked = _store.LaunchAtStartup;
            SliderAutoHide.Value = _store.ToolbarAutoHideSeconds;
            AutoHideLabel.Text = $"{(int)_store.ToolbarAutoHideSeconds}s";

            bool isIntuitive = _store.ToolbarAppearance == ToolbarAppearance.Intuitive;
            StyleSegmentButton(BtnAppearanceIntuitive, isIntuitive);
            StyleSegmentButton(BtnAppearanceMinimal, !isIntuitive);

            // 账号与签到同步
            var profile = _store.UserProfile;
            if (profile.IsLoggedIn)
            {
                SidebarUserName.Text = profile.Nickname;
                SidebarCheckInHint.Text = _store.CheckedInToday ? "已签到" : "去签到";
                SidebarCheckInHint.Foreground = _store.CheckedInToday
                    ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x8F, 0x95, 0x9E))
                    : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF));
                SidebarCheckInHint.Visibility = Visibility.Visible;

                AccountNicknameText.Text = profile.Nickname;
                AccountCreditText.Text = $"额度 {_store.CreditSummary}";
                AccountCreditText.Visibility = Visibility.Visible;
                AccountLoggedInActions.Visibility = Visibility.Visible;
                AccountLoggedOutActions.Visibility = Visibility.Collapsed;
            }
            else
            {
                SidebarUserName.Text = "登录豆包";
                SidebarCheckInHint.Visibility = Visibility.Collapsed;

                AccountNicknameText.Text = "未登录";
                AccountCreditText.Visibility = Visibility.Collapsed;
                AccountLoggedInActions.Visibility = Visibility.Collapsed;
                AccountLoggedOutActions.Visibility = Visibility.Visible;
            }

            CheckInStatusLabel.Text = _store.CheckedInToday ? _store.CheckInStatusText : (_store.CheckInStatusText == "未签到" ? "" : _store.CheckInStatusText);
            CheckInButton.Content = _store.IsCheckingIn ? "签到中..." : (_store.CheckedInToday ? "已签到" : "立即签到");
            CheckInButton.IsEnabled = !_store.IsCheckingIn && profile.IsLoggedIn;

            EngineStatusDot.Fill = _store.EngineReady
                ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x16, 0xA3, 0x4A))
                : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xF5, 0x9E, 0x0B));
            EngineStatusLabel.Text = _store.EngineReady ? "服务已连接" : "连接中";
        }
        finally
        {
            _syncingUi = false;
        }

        RefreshSkillViews();
        RefreshDisabledApps();
        RefreshLogs();
    }

    private static void StyleSegmentButton(System.Windows.Controls.Button btn, bool active)
    {
        btn.Background = active
            ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF))
            : System.Windows.Media.Brushes.Transparent;
        btn.Foreground = active
            ? System.Windows.Media.Brushes.White
            : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x4E, 0x59, 0x69));
    }

    private void RefreshSkillViews()
    {
        // 1. 实时预览舞台
        PreviewToolbarSkills.Children.Clear();
        foreach (var skill in _store.PrimaryToolbarSkills)
        {
            var captured = skill;
            bool isLead = captured.Id == "ask_doubao";
            var fg = isLead
                ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF))
                : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29));

            var sp = new StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            sp.Children.Add(new TextBlock
            {
                Text = captured.IconGlyph,
                FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"),
                FontSize = 12,
                Foreground = fg,
                VerticalAlignment = VerticalAlignment.Center
            });
            if (_store.ToolbarAppearance == ToolbarAppearance.Intuitive)
            {
                sp.Children.Add(new TextBlock
                {
                    Text = captured.Name,
                    FontSize = 12,
                    FontWeight = isLead ? FontWeights.SemiBold : FontWeights.Normal,
                    Foreground = fg,
                    Margin = new Thickness(4, 0, 0, 0),
                    VerticalAlignment = VerticalAlignment.Center
                });
            }

            var btn = new System.Windows.Controls.Button
            {
                Content = sp,
                Background = System.Windows.Media.Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Padding = new Thickness(8, 4, 8, 4),
                Cursor = System.Windows.Input.Cursors.Hand,
                ToolTip = $"点击预览「{captured.Name}」"
            };
            btn.Click += (_, _) => PreviewSkillRequested?.Invoke(captured);
            PreviewToolbarSkills.Children.Add(btn);
        }

        // 2. 技能管理拖拽列表（前 4 项工具栏 + 更多菜单）
        PrimarySkillsList.Children.Clear();
        OverflowSkillsList.Children.Clear();

        for (int i = 0; i < _store.Skills.Count; i++)
        {
            var row = CreateDraggableSkillRow(_store.Skills[i]);
            if (i < 4) PrimarySkillsList.Children.Add(row);
            else OverflowSkillsList.Children.Add(row);
        }
    }

    private Border CreateDraggableSkillRow(SelectionSkill skill)
    {
        var accentBrush = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF));
        var mutedBrush = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x8F, 0x95, 0x9E));

        var border = new Border
        {
            Background = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xF7, 0xF8, 0xFA)),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(14, 10, 14, 10),
            Margin = new Thickness(0, 0, 0, 7),
            AllowDrop = true,
            Tag = skill.Id,
            Cursor = System.Windows.Input.Cursors.SizeAll
        };

        var dock = new DockPanel();

        // 右侧开关 + 自定义技能编辑/删除按钮
        var rightPanel = new StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        DockPanel.SetDock(rightPanel, Dock.Right);

        if (!skill.IsBuiltIn)
        {
            var editBtn = new System.Windows.Controls.Button
            {
                Content = new TextBlock { Text = "\uE70F", FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"), FontSize = 12, Foreground = mutedBrush },
                Background = System.Windows.Media.Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Width = 26,
                Height = 26,
                Margin = new Thickness(0, 0, 4, 0),
                Cursor = System.Windows.Input.Cursors.Hand,
                ToolTip = "编辑"
            };
            editBtn.Click += (_, _) => OpenEditSkill(skill);

            var delBtn = new System.Windows.Controls.Button
            {
                Content = new TextBlock { Text = "\uE74D", FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"), FontSize = 12, Foreground = mutedBrush },
                Background = System.Windows.Media.Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Width = 26,
                Height = 26,
                Margin = new Thickness(0, 0, 6, 0),
                Cursor = System.Windows.Input.Cursors.Hand,
                ToolTip = "删除"
            };
            delBtn.Click += (_, _) => _store.DeleteSkill(skill.Id);

            rightPanel.Children.Add(editBtn);
            rightPanel.Children.Add(delBtn);
        }

        var toggle = new System.Windows.Controls.CheckBox
        {
            IsChecked = skill.IsEnabled,
            Style = (Style)FindResource("ModernSwitch"),
            VerticalAlignment = VerticalAlignment.Center
        };
        toggle.Click += (_, _) => _store.ToggleSkill(skill.Id);
        rightPanel.Children.Add(toggle);

        // 左侧 6 点拖拽把手 + 图标 + 名称
        var leftPanel = new StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        leftPanel.Children.Add(new TextBlock
        {
            Text = "⋮⋮",
            FontSize = 13,
            Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xBB, 0xBF, 0xC4)),
            Margin = new Thickness(0, 0, 11, 0),
            VerticalAlignment = VerticalAlignment.Center
        });
        leftPanel.Children.Add(new TextBlock
        {
            Text = skill.IconGlyph,
            FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"),
            FontSize = 14,
            Foreground = skill.IsEnabled ? accentBrush : mutedBrush,
            Width = 22,
            VerticalAlignment = VerticalAlignment.Center
        });
        leftPanel.Children.Add(new TextBlock
        {
            Text = skill.Name,
            FontSize = 13.5,
            FontWeight = FontWeights.Medium,
            Foreground = skill.IsEnabled
                ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29))
                : mutedBrush,
            VerticalAlignment = VerticalAlignment.Center
        });

        dock.Children.Add(rightPanel);
        dock.Children.Add(leftPanel);
        border.Child = dock;

        // 拖拽排序交互（支持同区及跨区无缝拖动）
        border.PreviewMouseLeftButtonDown += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject dep && FindAncestor<System.Windows.Controls.Primitives.ButtonBase>(dep) != null)
                return;
            _dragStartPoint = e.GetPosition(null);
            _draggingSkillId = skill.Id;
        };

        border.PreviewMouseMove += (_, e) =>
        {
            if (e.LeftButton != MouseButtonState.Pressed || _draggingSkillId != skill.Id) return;
            var pos = e.GetPosition(null);
            if (Math.Abs(pos.X - _dragStartPoint.X) > SystemParameters.MinimumHorizontalDragDistance ||
                Math.Abs(pos.Y - _dragStartPoint.Y) > SystemParameters.MinimumVerticalDragDistance)
            {
                border.Opacity = 0.55;
                DragDrop.DoDragDrop(border, new System.Windows.DataObject("DouPardSkillId", skill.Id), System.Windows.DragDropEffects.Move);
                border.Opacity = 1.0;
                _draggingSkillId = null;
            }
        };

        border.DragOver += (_, e) =>
        {
            if (e.Data.GetDataPresent("DouPardSkillId"))
            {
                e.Effects = System.Windows.DragDropEffects.Move;
                e.Handled = true;
            }
        };

        border.Drop += (_, e) =>
        {
            if (e.Data.GetData("DouPardSkillId") is string fromId && fromId != skill.Id)
            {
                _store.ReorderSkill(fromId, skill.Id);
                e.Handled = true;
            }
        };

        return border;
    }

    private static T? FindAncestor<T>(DependencyObject? current) where T : DependencyObject
    {
        while (current != null)
        {
            if (current is T match) return match;
            current = VisualTreeHelper.GetParent(current);
        }
        return null;
    }

    private void RefreshDisabledApps()
    {
        DisabledAppsPanel.Children.Clear();
        if (_store.DisabledApps.Count == 0)
        {
            DisabledAppsPanel.Children.Add(new Border
            {
                Background = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xF7, 0xF8, 0xFA)),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(16, 12, 16, 12),
                Child = new TextBlock { Text = "无", FontSize = 13, Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xBB, 0xBF, 0xC4)) }
            });
            return;
        }

        foreach (var entry in _store.DisabledApps)
        {
            var captured = entry;
            var dock = new DockPanel();
            var del = new System.Windows.Controls.Button
            {
                Content = new TextBlock { Text = "\uE8BB", FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"), FontSize = 10, Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x8F, 0x95, 0x9E)) },
                Background = System.Windows.Media.Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Width = 24,
                Height = 24,
                Cursor = System.Windows.Input.Cursors.Hand
            };
            DockPanel.SetDock(del, Dock.Right);
            del.Click += (_, _) => _store.EnableApp(captured.ProcessName);

            var label = new TextBlock
            {
                Text = $"{captured.DisplayName} ({captured.ProcessName}.exe)",
                FontSize = 13,
                Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29)),
                VerticalAlignment = VerticalAlignment.Center
            };
            dock.Children.Add(del);
            dock.Children.Add(label);

            DisabledAppsPanel.Children.Add(new Border
            {
                Background = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xF7, 0xF8, 0xFA)),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(16, 9, 12, 9),
                Margin = new Thickness(0, 0, 0, 6),
                Child = dock
            });
        }
    }

    private void RefreshLogs()
    {
        LogsTextBox.Text = _store.LogLines.Count == 0
            ? "暂无日志"
            : string.Join(Environment.NewLine, _store.LogLines.TakeLast(40));
        LogsTextBox.ScrollToEnd();
    }

    private void ToggleEnabled_Changed(object sender, RoutedEventArgs e)
    {
        if (_syncingUi) return;
        _store.Enabled = ToggleEnabled.IsChecked == true;
    }

    private void ToggleAutoCopy_Changed(object sender, RoutedEventArgs e)
    {
        if (_syncingUi) return;
        _store.AutoCopy = ToggleAutoCopy.IsChecked == true;
    }

    private void ToggleAutoCheckIn_Changed(object sender, RoutedEventArgs e)
    {
        if (_syncingUi) return;
        _store.AutoCheckInOnLaunch = ToggleAutoCheckIn.IsChecked == true;
    }

    private void ToggleStartup_Changed(object sender, RoutedEventArgs e)
    {
        if (_syncingUi) return;
        _store.LaunchAtStartup = ToggleStartup.IsChecked == true;
    }

    private void SliderAutoHide_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (_syncingUi) return;
        _store.ToolbarAutoHideSeconds = Math.Round(e.NewValue);
        AutoHideLabel.Text = $"{(int)_store.ToolbarAutoHideSeconds}s";
    }

    private void Appearance_Click(object sender, RoutedEventArgs e)
    {
        if (sender is System.Windows.Controls.Button btn && btn.Tag is string tag)
        {
            _store.ToolbarAppearance = tag == "Minimal" ? ToolbarAppearance.Minimal : ToolbarAppearance.Intuitive;
            RefreshAll();
        }
    }

    private void AddDisabledApp_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new OpenFileDialog
        {
            Title = "选择要禁用划词的应用程序",
            Filter = "应用程序 (*.exe)|*.exe"
        };
        if (dlg.ShowDialog(this) == true && !string.IsNullOrEmpty(dlg.FileName))
        {
            var procName = Path.GetFileNameWithoutExtension(dlg.FileName);
            _store.DisableApp(procName, procName);
        }
    }

    private void AddSkill_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new SkillEditorWindow(null) { Owner = this };
        if (dlg.ShowDialog() == true)
        {
            _store.SaveCustomSkill(null, dlg.SkillName, dlg.SkillIconGlyph, dlg.SkillPrompt);
        }
    }

    private void OpenEditSkill(SelectionSkill skill)
    {
        var dlg = new SkillEditorWindow(skill) { Owner = this };
        if (dlg.ShowDialog() == true)
        {
            _store.SaveCustomSkill(skill.Id, dlg.SkillName, dlg.SkillIconGlyph, dlg.SkillPrompt);
        }
    }

    private void StartQRLogin_Click(object sender, RoutedEventArgs e) => StartQRLoginRequested?.Invoke();
    private void RefreshAccount_Click(object sender, RoutedEventArgs e) => RefreshAccountRequested?.Invoke();
    private void Logout_Click(object sender, RoutedEventArgs e) => LogoutRequested?.Invoke();
    private void CheckIn_Click(object sender, RoutedEventArgs e) => CheckInRequested?.Invoke();
    private void VerifyFallback_Click(object sender, RoutedEventArgs e) => VerifyFallbackRequested?.Invoke();
    private void ClearLogs_Click(object sender, RoutedEventArgs e) => _store.ClearLogs();
}
