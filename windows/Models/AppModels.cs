using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;
using Microsoft.Win32;

namespace DouPard.Models;

public enum ToolbarAppearance
{
    Intuitive,
    Minimal
}

public enum SkillBehavior
{
    AiPrompt,
    Translate,
    Speak,
    Copy
}

public sealed class SelectionSkill : INotifyPropertyChanged
{
    private string _name = string.Empty;
    private string _iconGlyph = "\uE734";
    private string _promptTemplate = string.Empty;
    private bool _isEnabled = true;

    public string Id { get; set; } = string.Empty;
    public SkillBehavior Behavior { get; set; } = SkillBehavior.AiPrompt;
    public bool IsBuiltIn { get; set; }

    public string Name
    {
        get => _name;
        set { if (_name != value) { _name = value; OnPropertyChanged(); OnPropertyChanged(nameof(PopoverTitle)); } }
    }

    public string IconGlyph
    {
        get => _iconGlyph;
        set { if (_iconGlyph != value) { _iconGlyph = value; OnPropertyChanged(); } }
    }

    public string PromptTemplate
    {
        get => _promptTemplate;
        set { if (_promptTemplate != value) { _promptTemplate = value; OnPropertyChanged(); } }
    }

    public bool IsEnabled
    {
        get => _isEnabled;
        set { if (_isEnabled != value) { _isEnabled = value; OnPropertyChanged(); } }
    }

    public string PopoverTitle => Id switch
    {
        "ask_doubao" => "这里是我的回答",
        "translate" => "这里是我的翻译",
        "explain" => "这里是我的解释",
        "summarize" => "这里是我的总结",
        "search" => "AI 搜索结果",
        "polish" => "这里是我的润色",
        _ => Name
    };

    public string BuildPrompt(string text, string targetLang = "自动")
    {
        if (Id == "translate" || Behavior == SkillBehavior.Translate)
        {
            if (targetLang == "英文")
                return $"请将以下内容翻译为地道自然的英文，仅输出译文：\n\n{text}";
            if (targetLang == "中文")
                return $"请将以下内容翻译为流畅准确的中文，仅输出译文：\n\n{text}";
            return $"请将以下内容准确翻译为中文（若原文已是中文则翻译为英文），保持原意流畅自然，直接输出译文：\n\n{text}";
        }

        if (PromptTemplate.Contains("{selection}", StringComparison.Ordinal))
            return PromptTemplate.Replace("{selection}", text);

        if (string.IsNullOrWhiteSpace(PromptTemplate))
            return text;

        return $"{PromptTemplate}\n\n{text}";
    }

    public static List<SelectionSkill> CreateDefaults() =>
    [
        new() { Id = "ask_doubao", Name = "问问豆包", IconGlyph = "\uE734", PromptTemplate = "{selection}", Behavior = SkillBehavior.AiPrompt, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "translate", Name = "翻译", IconGlyph = "\uE8C1", PromptTemplate = "请将以下内容准确翻译为中文（若原文已是中文则翻译为英文）：\n\n{selection}", Behavior = SkillBehavior.Translate, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "explain", Name = "解释", IconGlyph = "\uEA80", PromptTemplate = "请用清晰简洁的中文解释以下内容的含义、要点与语境：\n\n{selection}", Behavior = SkillBehavior.AiPrompt, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "summarize", Name = "总结", IconGlyph = "\uE8FD", PromptTemplate = "请简明扼要地总结以下内容的核心要点：\n\n{selection}", Behavior = SkillBehavior.AiPrompt, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "search", Name = "AI 搜索", IconGlyph = "\uE774", PromptTemplate = "请结合最新背景信息，全面检索并梳理以下主题的核心事实、来源与关键结论：\n\n{selection}", Behavior = SkillBehavior.AiPrompt, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "polish", Name = "润色", IconGlyph = "\uE70F", PromptTemplate = "请帮我润色优化以下文字，使其表达更流畅自然，直接给出润色结果：\n\n{selection}", Behavior = SkillBehavior.AiPrompt, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "read", Name = "朗读", IconGlyph = "\uE767", PromptTemplate = "", Behavior = SkillBehavior.Speak, IsEnabled = true, IsBuiltIn = true },
        new() { Id = "copy", Name = "复制", IconGlyph = "\uE8C8", PromptTemplate = "", Behavior = SkillBehavior.Copy, IsEnabled = true, IsBuiltIn = true }
    ];

    public static readonly string[] CustomIconGlyphs =
    [
        "\uE734", "\uE70F", "\uE8A5", "\uE721",
        "\uE943", "\uE945", "\uE736", "\uE8BD",
        "\uE73E", "\uE8FD", "\uE774", "\uEA80"
    ];

    public event PropertyChangedEventHandler? PropertyChanged;
    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed class DisabledAppEntry
{
    public string ProcessName { get; set; } = string.Empty;
    public string DisplayName { get; set; } = string.Empty;
}

public sealed class DoubaoUserProfile
{
    public string UserId { get; set; } = string.Empty;
    public string Nickname { get; set; } = string.Empty;
    public string AvatarUrl { get; set; } = string.Empty;
    public bool IsLoggedIn => !string.IsNullOrWhiteSpace(UserId);
}

public sealed class DoubaoCheckInResult
{
    public bool Success { get; init; }
    public bool AlreadyCheckedIn { get; init; }
    public string Message { get; init; } = string.Empty;
}

public sealed class PersistedConfig
{
    public bool Enabled { get; set; } = true;
    public ToolbarAppearance ToolbarAppearance { get; set; } = ToolbarAppearance.Intuitive;
    public bool AutoCopy { get; set; } = false;
    public bool AutoCheckInOnLaunch { get; set; } = true;
    public double ToolbarAutoHideSeconds { get; set; } = 6.0;
    public bool LaunchAtStartup { get; set; } = false;
    public string LastCheckInDay { get; set; } = string.Empty;
    public List<SelectionSkill> Skills { get; set; } = SelectionSkill.CreateDefaults();
    public List<DisabledAppEntry> DisabledApps { get; set; } = [];
}

public sealed class AppStore : INotifyPropertyChanged
{
    private const string StartupRegPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string StartupValueName = "DouPard";

    private readonly string _configPath;
    private bool _isLoading;

    private bool _enabled = true;
    private ToolbarAppearance _toolbarAppearance = ToolbarAppearance.Intuitive;
    private bool _autoCopy;
    private bool _autoCheckInOnLaunch = true;
    private double _toolbarAutoHideSeconds = 6.0;
    private bool _launchAtStartup;

    private bool _engineReady;
    private DoubaoUserProfile _userProfile = new();
    private string _creditSummary = "—";
    private string _checkInStatusText = "未签到";
    private bool _checkedInToday;
    private bool _isCheckingIn;

    public ObservableCollection<SelectionSkill> Skills { get; } = [];
    public ObservableCollection<DisabledAppEntry> DisabledApps { get; } = [];
    public ObservableCollection<string> LogLines { get; } = [];

    public event Action? ConfigChanged;
    public event PropertyChangedEventHandler? PropertyChanged;

    public AppStore()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var dir = Path.Combine(appData, "DouPard");
        Directory.CreateDirectory(dir);
        _configPath = Path.Combine(dir, "config.json");
        Load();
    }

    public bool Enabled
    {
        get => _enabled;
        set { if (_enabled != value) { _enabled = value; OnPropertyChanged(); Save(); } }
    }

    public ToolbarAppearance ToolbarAppearance
    {
        get => _toolbarAppearance;
        set { if (_toolbarAppearance != value) { _toolbarAppearance = value; OnPropertyChanged(); Save(); } }
    }

    public bool AutoCopy
    {
        get => _autoCopy;
        set { if (_autoCopy != value) { _autoCopy = value; OnPropertyChanged(); Save(); } }
    }

    public bool AutoCheckInOnLaunch
    {
        get => _autoCheckInOnLaunch;
        set { if (_autoCheckInOnLaunch != value) { _autoCheckInOnLaunch = value; OnPropertyChanged(); Save(); } }
    }

    public double ToolbarAutoHideSeconds
    {
        get => _toolbarAutoHideSeconds;
        set { if (Math.Abs(_toolbarAutoHideSeconds - value) > 0.01) { _toolbarAutoHideSeconds = value; OnPropertyChanged(); Save(); } }
    }

    public bool LaunchAtStartup
    {
        get => _launchAtStartup;
        set
        {
            if (_launchAtStartup != value)
            {
                _launchAtStartup = value;
                ApplyWindowsStartup(value);
                OnPropertyChanged();
                Save();
            }
        }
    }

    public bool EngineReady
    {
        get => _engineReady;
        set { if (_engineReady != value) { _engineReady = value; OnPropertyChanged(); } }
    }

    public DoubaoUserProfile UserProfile
    {
        get => _userProfile;
        set { _userProfile = value; OnPropertyChanged(); }
    }

    public string CreditSummary
    {
        get => _creditSummary;
        set { if (_creditSummary != value) { _creditSummary = value; OnPropertyChanged(); } }
    }

    public string CheckInStatusText
    {
        get => _checkInStatusText;
        set { if (_checkInStatusText != value) { _checkInStatusText = value; OnPropertyChanged(); } }
    }

    public bool CheckedInToday
    {
        get => _checkedInToday;
        set { if (_checkedInToday != value) { _checkedInToday = value; OnPropertyChanged(); } }
    }

    public bool IsCheckingIn
    {
        get => _isCheckingIn;
        set { if (_isCheckingIn != value) { _isCheckingIn = value; OnPropertyChanged(); } }
    }

    public List<SelectionSkill> PrimaryToolbarSkills => Skills.Where(s => s.IsEnabled).Take(4).ToList();
    public List<SelectionSkill> OverflowToolbarSkills => Skills.Where(s => s.IsEnabled).Skip(4).ToList();

    public void ReorderSkill(string fromId, string toId)
    {
        if (fromId == toId) return;
        var fromIdx = Skills.ToList().FindIndex(s => s.Id == fromId);
        var toIdx = Skills.ToList().FindIndex(s => s.Id == toId);
        if (fromIdx < 0 || toIdx < 0 || fromIdx == toIdx) return;

        Skills.Move(fromIdx, toIdx);
        Save();
    }

    public void ToggleSkill(string id)
    {
        var skill = Skills.FirstOrDefault(s => s.Id == id);
        if (skill == null) return;
        if (skill.IsEnabled && Skills.Count(s => s.IsEnabled) <= 1) return;
        skill.IsEnabled = !skill.IsEnabled;
        Save();
    }

    public void SaveCustomSkill(string? existingId, string name, string iconGlyph, string promptTemplate)
    {
        var trimmedName = name.Trim();
        var trimmedPrompt = promptTemplate.Trim();
        if (string.IsNullOrEmpty(trimmedName) || string.IsNullOrEmpty(trimmedPrompt)) return;

        if (!string.IsNullOrEmpty(existingId))
        {
            var target = Skills.FirstOrDefault(s => s.Id == existingId);
            if (target != null)
            {
                target.Name = trimmedName;
                target.IconGlyph = iconGlyph;
                target.PromptTemplate = trimmedPrompt;
                Save();
                return;
            }
        }

        var created = new SelectionSkill
        {
            Id = "custom_" + Guid.NewGuid().ToString("N")[..8],
            Name = trimmedName,
            IconGlyph = iconGlyph,
            PromptTemplate = trimmedPrompt,
            Behavior = SkillBehavior.AiPrompt,
            IsEnabled = true,
            IsBuiltIn = false
        };
        Skills.Insert(Math.Min(4, Skills.Count), created);
        Save();
    }

    public void DeleteSkill(string id)
    {
        var target = Skills.FirstOrDefault(s => s.Id == id);
        if (target == null || target.IsBuiltIn) return;
        Skills.Remove(target);
        Save();
    }

    public bool IsAppDisabled(string? processName)
    {
        if (string.IsNullOrWhiteSpace(processName)) return false;
        return DisabledApps.Any(a => a.ProcessName.Equals(processName, StringComparison.OrdinalIgnoreCase));
    }

    public void DisableApp(string processName, string displayName)
    {
        if (string.IsNullOrWhiteSpace(processName)) return;
        if (IsAppDisabled(processName)) return;
        DisabledApps.Add(new DisabledAppEntry
        {
            ProcessName = processName,
            DisplayName = string.IsNullOrWhiteSpace(displayName) ? processName : displayName
        });
        Log($"已在「{displayName}」中禁用划词");
        Save();
    }

    public void EnableApp(string processName)
    {
        var item = DisabledApps.FirstOrDefault(a => a.ProcessName.Equals(processName, StringComparison.OrdinalIgnoreCase));
        if (item != null)
        {
            DisabledApps.Remove(item);
            Save();
        }
    }

    public void MarkCheckedInToday(string message = "今日已签到")
    {
        CheckedInToday = true;
        CheckInStatusText = message;
        Save();
    }

    public void Log(string msg)
    {
        var line = $"[{DateTime.Now:HH:mm:ss}] {msg}";
        System.Windows.Application.Current?.Dispatcher.BeginInvoke(() =>
        {
            LogLines.Add(line);
            while (LogLines.Count > 160) LogLines.RemoveAt(0);
        });
    }

    public void ClearLogs() => LogLines.Clear();

    private static string TodayKey() => DateTime.Now.ToString("yyyy-MM-dd");

    private void Load()
    {
        _isLoading = true;
        try
        {
            PersistedConfig? cfg = null;
            if (File.Exists(_configPath))
            {
                var json = File.ReadAllText(_configPath);
                cfg = JsonSerializer.Deserialize<PersistedConfig>(json);
            }

            cfg ??= new PersistedConfig();
            _enabled = cfg.Enabled;
            _toolbarAppearance = cfg.ToolbarAppearance;
            _autoCopy = cfg.AutoCopy;
            _autoCheckInOnLaunch = cfg.AutoCheckInOnLaunch;
            _toolbarAutoHideSeconds = Math.Clamp(cfg.ToolbarAutoHideSeconds, 3.0, 15.0);
            _launchAtStartup = ReadWindowsStartup();

            Skills.Clear();
            var list = (cfg.Skills != null && cfg.Skills.Count > 0) ? cfg.Skills : SelectionSkill.CreateDefaults();
            foreach (var s in list) Skills.Add(s);

            DisabledApps.Clear();
            if (cfg.DisabledApps != null)
            {
                foreach (var a in cfg.DisabledApps) DisabledApps.Add(a);
            }

            if (cfg.LastCheckInDay == TodayKey())
            {
                _checkedInToday = true;
                _checkInStatusText = "今日已签到";
            }
        }
        catch
        {
            Skills.Clear();
            foreach (var s in SelectionSkill.CreateDefaults()) Skills.Add(s);
        }
        finally
        {
            _isLoading = false;
        }
    }

    public void Save()
    {
        if (_isLoading) return;
        try
        {
            var cfg = new PersistedConfig
            {
                Enabled = _enabled,
                ToolbarAppearance = _toolbarAppearance,
                AutoCopy = _autoCopy,
                AutoCheckInOnLaunch = _autoCheckInOnLaunch,
                ToolbarAutoHideSeconds = _toolbarAutoHideSeconds,
                LaunchAtStartup = _launchAtStartup,
                LastCheckInDay = _checkedInToday ? TodayKey() : string.Empty,
                Skills = Skills.ToList(),
                DisabledApps = DisabledApps.ToList()
            };
            var json = JsonSerializer.Serialize(cfg, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(_configPath, json);
            ConfigChanged?.Invoke();
        }
        catch { }
    }

    private static bool ReadWindowsStartup()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(StartupRegPath, false);
            return key?.GetValue(StartupValueName) is string s && !string.IsNullOrEmpty(s);
        }
        catch { return false; }
    }

    private static void ApplyWindowsStartup(bool enable)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(StartupRegPath, true);
            if (key == null) return;
            if (enable)
            {
                var exe = Environment.ProcessPath;
                if (!string.IsNullOrEmpty(exe))
                    key.SetValue(StartupValueName, $"\"{exe}\" --minimized");
            }
            else
            {
                key.DeleteValue(StartupValueName, false);
            }
        }
        catch { }
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
