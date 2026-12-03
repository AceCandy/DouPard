using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using DouPard.Models;
using DouPard.Native;
using DouPard.Services;
using WinForms = System.Windows.Forms;

namespace DouPard.Views;

public partial class NativeResultWindow : Window
{
    private readonly DoubaoApiBridge _api;

    private SelectionSkill _skill = SelectionSkill.CreateDefaults()[2];
    private string _selectedText = string.Empty;
    private string _responseText = string.Empty;
    private string _latestAnswer = string.Empty;
    private string? _conversationId;
    private string? _sectionId;
    private string? _currentReqId;
    private IntPtr _targetHwnd;
    private bool _isStreaming;
    private bool _isSpeaking;
    private bool _isPinned;
    private string _translateTarget = "自动";

    public bool IsPinned => _isPinned;

    public event Action? RequestLogin;
    public event Action<string>? LogMessage;

    public NativeResultWindow(DoubaoApiBridge api)
    {
        _api = api;
        InitializeComponent();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var hwnd = new WindowInteropHelper(this).Handle;
        Win32.MakeWindowToolOnly(hwnd);
    }

    public void Present(SelectionSkill skill, string text, int screenX, int screenY, IntPtr targetHwnd)
    {
        _api.StopSpeak();
        _isSpeaking = false;
        UpdateSpeakVisual();

        if (!string.IsNullOrEmpty(_currentReqId))
            _api.AbortStream(_currentReqId);

        _targetHwnd = targetHwnd;
        PositionNear(screenX, screenY);

        Show();
        RunInitialSkill(skill, text);
    }

    public void SpeakDirectly(string text)
    {
        _api.StartSpeak(text, playing =>
        {
            Dispatcher.BeginInvoke(() =>
            {
                _isSpeaking = playing;
                UpdateSpeakVisual();
            });
        });
    }

    public void HidePopover()
    {
        if (!string.IsNullOrEmpty(_currentReqId))
        {
            _api.AbortStream(_currentReqId);
            _currentReqId = null;
        }
        _api.StopSpeak();
        _isSpeaking = false;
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

    private void PositionNear(int screenX, int screenY)
    {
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

        double left = dipX - Width * 0.35;
        double top = dipY + 18;
        if (top + Height > waBottom - 10)
            top = dipY - Height - 16;

        Left = Math.Clamp(left, waLeft + 10, Math.Max(waLeft + 10, waRight - Width - 10));
        Top = Math.Clamp(top, waTop + 10, Math.Max(waTop + 10, waBottom - Height - 10));
    }

    private void RunInitialSkill(SelectionSkill skill, string text)
    {
        if (!string.IsNullOrEmpty(_currentReqId))
            _api.AbortStream(_currentReqId);

        _skill = skill;
        _selectedText = text;
        _responseText = string.Empty;
        _latestAnswer = string.Empty;
        _conversationId = null;
        _sectionId = null;
        _isStreaming = true;

        TitleText.Text = skill.PopoverTitle;
        QuoteText.Text = text;
        QuoteBlock.Visibility = string.IsNullOrWhiteSpace(text) ? Visibility.Collapsed : Visibility.Visible;
        TranslateLangBox.Visibility = (skill.Behavior == SkillBehavior.Translate || skill.Id == "translate")
            ? Visibility.Visible : Visibility.Collapsed;

        AnswerTextBox.Text = "正在思考...";
        AnswerTextBox.Visibility = Visibility.Visible;
        ErrorPanel.Visibility = Visibility.Collapsed;
        ActionBar.Visibility = Visibility.Collapsed;
        FollowUpContainer.Children.Clear();
        StreamingDot.Visibility = Visibility.Visible;

        var reqId = Guid.NewGuid().ToString("N");
        _currentReqId = reqId;

        if (skill.Behavior == SkillBehavior.Translate || skill.Id == "translate")
        {
            int targetCode = _translateTarget switch
            {
                "中文" => 1,
                "英文" => 2,
                _ => text.Any(c => c >= 0x4E00 && c <= 0x9FFF) ? 2 : 1
            };

            _ = Task.Run(async () =>
            {
                var (translated, err) = await _api.QuickTranslateAsync(text, targetCode);
                await Dispatcher.InvokeAsync(() =>
                {
                    if (_currentReqId != reqId) return;
                    if (!string.IsNullOrEmpty(translated))
                    {
                        _responseText = translated;
                        _latestAnswer = translated;
                        AnswerTextBox.Text = translated;
                        _isStreaming = false;
                        _currentReqId = null;
                        StreamingDot.Visibility = Visibility.Collapsed;
                        ActionBar.Visibility = Visibility.Visible;
                        return;
                    }
                    if (!string.IsNullOrEmpty(err) && err.Contains("登录"))
                    {
                        ShowError("请先登录豆包账号", needsLogin: true);
                        return;
                    }
                    StartStreamSkill(reqId, skill, text);
                });
            });
            return;
        }

        StartStreamSkill(reqId, skill, text);
    }

    private void StartStreamSkill(string reqId, SelectionSkill skill, string text)
    {
        var prompt = skill.BuildPrompt(text, _translateTarget);
        LogMessage?.Invoke($"小窗发起「{skill.Name}」（{text.Length} 字）");

        _api.StartStreamCompletion(reqId, prompt, null, null, new StreamCallbacks
        {
            OnDelta = chunk => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                _responseText += chunk;
                _latestAnswer = _responseText;
                AnswerTextBox.Text = _responseText;
                ContentScroll.ScrollToEnd();
            }),
            OnMeta = (cid, sid, _) => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                if (!string.IsNullOrEmpty(cid)) _conversationId = cid;
                if (!string.IsNullOrEmpty(sid)) _sectionId = sid;
            }),
            OnComplete = _ => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                _isStreaming = false;
                _currentReqId = null;
                StreamingDot.Visibility = Visibility.Collapsed;
                ActionBar.Visibility = Visibility.Visible;
            }),
            OnError = (code, msg) => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                bool loginErr = code == 710012001 || code == 401 || msg.Contains("登录");
                ShowError(loginErr ? "请先登录豆包账号" : msg, loginErr);
            })
        });
    }

    private void ShowError(string msg, bool needsLogin)
    {
        _isStreaming = false;
        _currentReqId = null;
        StreamingDot.Visibility = Visibility.Collapsed;
        AnswerTextBox.Visibility = Visibility.Collapsed;
        ErrorText.Text = msg;
        LoginPromptButton.Visibility = needsLogin ? Visibility.Visible : Visibility.Collapsed;
        ErrorPanel.Visibility = Visibility.Visible;
    }

    private void RunFollowUp(string question)
    {
        if (_isStreaming) return;
        if (!string.IsNullOrEmpty(_currentReqId))
            _api.AbortStream(_currentReqId);

        _isStreaming = true;
        StreamingDot.Visibility = Visibility.Visible;
        ActionBar.Visibility = Visibility.Collapsed;

        // 追加追问块
        var turnPanel = new StackPanel { Margin = new Thickness(0, 8, 0, 4) };
        var qGrid = new Grid { Margin = new Thickness(0, 0, 0, 6) };
        qGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        qGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var bar = new Border
        {
            Width = 2.5,
            CornerRadius = new CornerRadius(1.5),
            Background = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x40, 0x88, 0xFF)),
            Margin = new Thickness(0, 2, 9, 2)
        };
        var qText = new TextBlock
        {
            Text = question,
            Foreground = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0xB8, 0xFF, 0xFF, 0xFF)),
            FontSize = 12.5,
            FontWeight = FontWeights.Medium,
            TextWrapping = TextWrapping.Wrap
        };
        Grid.SetColumn(bar, 0);
        Grid.SetColumn(qText, 1);
        qGrid.Children.Add(bar);
        qGrid.Children.Add(qText);

        var aBox = new System.Windows.Controls.TextBox
        {
            Text = "正在思考...",
            IsReadOnly = true,
            BorderThickness = new Thickness(0),
            Background = System.Windows.Media.Brushes.Transparent,
            Foreground = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0xF2, 0xFF, 0xFF, 0xFF)),
            FontSize = 14,
            TextWrapping = TextWrapping.Wrap,
            Padding = new Thickness(0)
        };

        turnPanel.Children.Add(qGrid);
        turnPanel.Children.Add(aBox);
        FollowUpContainer.Children.Add(turnPanel);
        ContentScroll.ScrollToEnd();

        var reqId = Guid.NewGuid().ToString("N");
        _currentReqId = reqId;
        var turnAnswer = string.Empty;

        var actualPrompt = !string.IsNullOrEmpty(_conversationId)
            ? question
            : $"背景原文：{_selectedText}\n上文回复：{_responseText}\n\n继续提问：{question}";

        _api.StartStreamCompletion(reqId, actualPrompt, _conversationId, _sectionId, new StreamCallbacks
        {
            OnDelta = chunk => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                turnAnswer += chunk;
                _latestAnswer = turnAnswer;
                aBox.Text = turnAnswer;
                ContentScroll.ScrollToEnd();
            }),
            OnMeta = (cid, sid, _) => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                if (!string.IsNullOrEmpty(cid)) _conversationId = cid;
                if (!string.IsNullOrEmpty(sid)) _sectionId = sid;
            }),
            OnComplete = _ => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                _isStreaming = false;
                _currentReqId = null;
                StreamingDot.Visibility = Visibility.Collapsed;
                ActionBar.Visibility = Visibility.Visible;
            }),
            OnError = (_, msg) => Dispatcher.BeginInvoke(() =>
            {
                if (_currentReqId != reqId) return;
                aBox.Text = $"请求失败：{msg}";
                _isStreaming = false;
                _currentReqId = null;
                StreamingDot.Visibility = Visibility.Collapsed;
                ActionBar.Visibility = Visibility.Visible;
            })
        });
    }

    private void FlashToast(string text)
    {
        ToastText.Text = text;
        ToastText.Visibility = Visibility.Visible;
        _ = Task.Delay(1400).ContinueWith(_ => Dispatcher.BeginInvoke(() =>
        {
            if (ToastText.Text == text) ToastText.Visibility = Visibility.Collapsed;
        }));
    }

    private void UpdateSpeakVisual()
    {
        SpeakGlyph.Foreground = _isSpeaking
            ? new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x40, 0x8A, 0xFF))
            : new SolidColorBrush(System.Windows.Media.Color.FromArgb(0xB8, 0xFF, 0xFF, 0xFF));
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed) DragMove();
    }

    private void Window_KeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == Key.Escape) HidePopover();
    }

    private void PinButton_Click(object sender, RoutedEventArgs e)
    {
        _isPinned = !_isPinned;
        PinButton.Opacity = _isPinned ? 1.0 : 0.65;
        FlashToast(_isPinned ? "已置顶" : "取消置顶");
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e) => HidePopover();

    private void TranslateLangBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!IsLoaded) return;
        if (TranslateLangBox.SelectedItem is ComboBoxItem item && item.Content is string lang)
        {
            _translateTarget = lang;
            if (!string.IsNullOrEmpty(_selectedText))
                RunInitialSkill(_skill, _selectedText);
        }
    }

    private void ReplaceButton_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_latestAnswer)) return;
        _ = TextExtractor.PasteIntoWindowAsync(_targetHwnd, _latestAnswer, insertBelow: false);
        FlashToast("已替换");
    }

    private void InsertBelowButton_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_latestAnswer)) return;
        _ = TextExtractor.PasteIntoWindowAsync(_targetHwnd, _latestAnswer, insertBelow: true);
        FlashToast("已插入");
    }

    private void SpeakButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isSpeaking)
        {
            _api.StopSpeak();
            _isSpeaking = false;
            UpdateSpeakVisual();
            return;
        }
        if (string.IsNullOrWhiteSpace(_latestAnswer)) return;
        SpeakDirectly(_latestAnswer);
    }

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_latestAnswer)) return;
        try { System.Windows.Clipboard.SetText(_latestAnswer); } catch { }
        FlashToast("已复制");
    }

    private void RegenerateButton_Click(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrEmpty(_selectedText))
            RunInitialSkill(_skill, _selectedText);
    }

    private void ThumbUpButton_Click(object sender, RoutedEventArgs e) => FlashToast("已点赞");
    private void ThumbDownButton_Click(object sender, RoutedEventArgs e) => FlashToast("已反馈");

    private void LoginPromptButton_Click(object sender, RoutedEventArgs e) => RequestLogin?.Invoke();

    private void FollowUpInput_TextChanged(object sender, TextChangedEventArgs e)
    {
        InputPlaceholder.Visibility = string.IsNullOrEmpty(FollowUpInput.Text) ? Visibility.Visible : Visibility.Collapsed;
    }

    private void FollowUpInput_KeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            SubmitFollowUp();
        }
    }

    private void SendButton_Click(object sender, RoutedEventArgs e) => SubmitFollowUp();

    private void SubmitFollowUp()
    {
        var q = FollowUpInput.Text.Trim();
        if (string.IsNullOrEmpty(q) || _isStreaming) return;
        FollowUpInput.Text = string.Empty;
        RunFollowUp(q);
    }
}
