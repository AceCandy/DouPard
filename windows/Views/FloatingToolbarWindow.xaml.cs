using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using DouPard.Models;
using DouPard.Native;
using WinForms = System.Windows.Forms;

namespace DouPard.Views;

public partial class FloatingToolbarWindow : Window
{
    private readonly DispatcherTimer _autoHideTimer;
    private string _selectedText = string.Empty;
    private string _sourceProcess = string.Empty;
    private string _sourceDisplayName = string.Empty;
    private List<SelectionSkill> _overflowSkills = [];

    public event Action<SelectionSkill, string>? SkillSelected;
    public event Action<string, string>? DisableForAppRequested;
    public event Action? DisableGloballyRequested;
    public event Action? OpenSettingsRequested;

    public FloatingToolbarWindow()
    {
        InitializeComponent();
        _autoHideTimer = new DispatcherTimer();
        _autoHideTimer.Tick += (_, _) => HideToolbar();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var hwnd = new WindowInteropHelper(this).Handle;
        Win32.MakeWindowNonActivating(hwnd);
    }

    public void ShowAt(
        int screenX,
        int screenY,
        string text,
        string sourceProcess,
        string sourceDisplayName,
        List<SelectionSkill> primarySkills,
        List<SelectionSkill> overflowSkills,
        ToolbarAppearance appearance,
        double autoHideSeconds)
    {
        _selectedText = text;
        _sourceProcess = sourceProcess;
        _sourceDisplayName = sourceDisplayName;
        _overflowSkills = overflowSkills;

        SkillsPanel.Children.Clear();
        foreach (var skill in primarySkills)
        {
            SkillsPanel.Children.Add(CreateSkillButton(skill, appearance));
        }

        Show();
        UpdateLayout();

        // 转换物理像素到 WPF DIP 并安全钳制到所在屏幕工作区
        var source = PresentationSource.FromVisual(this);
        double dpiX = source?.CompositionTarget?.TransformToDevice.M11 ?? 1.0;
        double dpiY = source?.CompositionTarget?.TransformToDevice.M22 ?? 1.0;

        double dipX = screenX / dpiX;
        double dipY = screenY / dpiY;

        var screen = WinForms.Screen.FromPoint(new System.Drawing.Point(screenX, screenY));
        var wa = screen.WorkingArea;
        double waLeft = wa.Left / dpiX;
        double waTop = wa.Top / dpiY;
        double waRight = wa.Right / dpiX;
        double waBottom = wa.Bottom / dpiY;

        double left = dipX - ActualWidth / 2.0;
        double top = dipY - ActualHeight - 10;
        if (top < waTop + 6)
            top = dipY + 18;

        Left = Math.Clamp(left, waLeft + 6, Math.Max(waLeft + 6, waRight - ActualWidth - 6));
        Top = Math.Clamp(top, waTop + 6, Math.Max(waTop + 6, waBottom - ActualHeight - 6));

        _autoHideTimer.Stop();
        if (autoHideSeconds > 0)
        {
            _autoHideTimer.Interval = TimeSpan.FromSeconds(autoHideSeconds);
            _autoHideTimer.Start();
        }
    }

    public void HideToolbar()
    {
        _autoHideTimer.Stop();
        if (IsVisible) Hide();
    }

    public bool ContainsScreenPoint(int screenX, int screenY)
    {
        if (!IsVisible) return false;
        var source = PresentationSource.FromVisual(this);
        double dpiX = source?.CompositionTarget?.TransformToDevice.M11 ?? 1.0;
        double dpiY = source?.CompositionTarget?.TransformToDevice.M22 ?? 1.0;
        double x = screenX / dpiX;
        double y = screenY / dpiY;
        return x >= Left && x <= Left + ActualWidth && y >= Top && y <= Top + ActualHeight;
    }

    private System.Windows.Controls.Button CreateSkillButton(SelectionSkill skill, ToolbarAppearance appearance)
    {
        bool isLead = skill.Id == "ask_doubao";
        var fg = isLead
            ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF))
            : new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29));

        var sp = new StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        sp.Children.Add(new TextBlock
        {
            Text = skill.IconGlyph,
            FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"),
            FontSize = 12.5,
            Foreground = fg,
            VerticalAlignment = VerticalAlignment.Center
        });

        if (appearance == ToolbarAppearance.Intuitive)
        {
            sp.Children.Add(new TextBlock
            {
                Text = skill.Name,
                FontSize = 12.5,
                FontWeight = isLead ? FontWeights.SemiBold : FontWeights.Normal,
                Foreground = fg,
                Margin = new Thickness(5, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center
            });
        }

        var btn = new System.Windows.Controls.Button
        {
            Content = sp,
            ToolTip = skill.Name,
            Cursor = System.Windows.Input.Cursors.Hand,
            Background = System.Windows.Media.Brushes.Transparent,
            BorderThickness = new Thickness(0),
            Padding = appearance == ToolbarAppearance.Intuitive ? new Thickness(9, 5, 9, 5) : new Thickness(8, 5, 8, 5),
            Margin = new Thickness(1, 0, 1, 0)
        };

        var hoverBg = isLead
            ? new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x22, 0x29, 0x62, 0xFF))
            : new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x14, 0x00, 0x00, 0x00));

        var border = new FrameworkElementFactory(typeof(Border));
        border.Name = "bd";
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(13));
        border.SetValue(Border.BackgroundProperty, System.Windows.Media.Brushes.Transparent);
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(System.Windows.Controls.Control.PaddingProperty));

        var cp = new FrameworkElementFactory(typeof(ContentPresenter));
        cp.SetValue(ContentPresenter.HorizontalAlignmentProperty, System.Windows.HorizontalAlignment.Center);
        cp.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(cp);

        var tpl = new ControlTemplate(typeof(System.Windows.Controls.Button)) { VisualTree = border };
        var trig = new Trigger { Property = UIElement.IsMouseOverProperty, Value = true };
        trig.Setters.Add(new Setter(Border.BackgroundProperty, hoverBg, "bd"));
        tpl.Triggers.Add(trig);
        btn.Template = tpl;

        btn.Click += (_, _) =>
        {
            HideToolbar();
            SkillSelected?.Invoke(skill, _selectedText);
        };
        return btn;
    }

    private void MoreButton_Click(object sender, RoutedEventArgs e)
    {
        _autoHideTimer.Stop();
        var menu = new ContextMenu();

        foreach (var skill in _overflowSkills)
        {
            var captured = skill;
            var item = new MenuItem { Header = captured.Name };
            item.Click += (_, _) =>
            {
                HideToolbar();
                SkillSelected?.Invoke(captured, _selectedText);
            };
            menu.Items.Add(item);
        }

        if (_overflowSkills.Count > 0)
            menu.Items.Add(new Separator());

        if (!string.IsNullOrWhiteSpace(_sourceProcess))
        {
            var label = string.IsNullOrWhiteSpace(_sourceDisplayName) ? _sourceProcess : _sourceDisplayName;
            var disableApp = new MenuItem { Header = $"在「{label}」中禁用" };
            disableApp.Click += (_, _) =>
            {
                HideToolbar();
                DisableForAppRequested?.Invoke(_sourceProcess, label);
            };
            menu.Items.Add(disableApp);
        }

        var disableAll = new MenuItem { Header = "全局禁用" };
        disableAll.Click += (_, _) =>
        {
            HideToolbar();
            DisableGloballyRequested?.Invoke();
        };
        menu.Items.Add(disableAll);

        menu.Items.Add(new Separator());
        var settingsItem = new MenuItem { Header = "自定义设置..." };
        settingsItem.Click += (_, _) =>
        {
            HideToolbar();
            OpenSettingsRequested?.Invoke();
        };
        menu.Items.Add(settingsItem);

        menu.PlacementTarget = MoreButton;
        menu.IsOpen = true;
    }
}
