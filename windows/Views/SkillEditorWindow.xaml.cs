using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using DouPard.Models;

namespace DouPard.Views;

public partial class SkillEditorWindow : Window
{
    private string _selectedGlyph = "\uE734";
    private readonly List<System.Windows.Controls.Button> _iconButtons = [];

    public string SkillName => NameInput.Text.Trim();
    public string SkillIconGlyph => _selectedGlyph;
    public string SkillPrompt => PromptInput.Text.Trim();

    public SkillEditorWindow(SelectionSkill? existing)
    {
        InitializeComponent();

        if (existing != null)
        {
            HeadingText.Text = "编辑技能";
            NameInput.Text = existing.Name;
            _selectedGlyph = existing.IconGlyph;
            PromptInput.Text = existing.PromptTemplate;
        }
        else
        {
            HeadingText.Text = "添加技能";
            PromptInput.Text = "请帮我分析以下内容：\n{selection}";
        }

        BuildIconPicker();
    }

    private void BuildIconPicker()
    {
        IconGrid.Children.Clear();
        _iconButtons.Clear();

        foreach (var glyph in SelectionSkill.CustomIconGlyphs)
        {
            var g = glyph;
            var btn = new System.Windows.Controls.Button
            {
                Content = new TextBlock
                {
                    Text = g,
                    FontFamily = new System.Windows.Media.FontFamily("Segoe MDL2 Assets"),
                    FontSize = 15,
                    HorizontalAlignment = System.Windows.HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                },
                Tag = g,
                Height = 34,
                Margin = new Thickness(3),
                BorderThickness = new Thickness(0),
                Cursor = System.Windows.Input.Cursors.Hand
            };
            btn.Click += (_, _) =>
            {
                _selectedGlyph = g;
                RefreshIconSelection();
            };
            _iconButtons.Add(btn);
            IconGrid.Children.Add(btn);
        }

        RefreshIconSelection();
    }

    private void RefreshIconSelection()
    {
        var activeBg = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x28, 0x29, 0x62, 0xFF));
        var activeFg = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x29, 0x62, 0xFF));
        var normalBg = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x0D, 0x00, 0x00, 0x00));
        var normalFg = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x1F, 0x23, 0x29));

        foreach (var btn in _iconButtons)
        {
            bool active = (btn.Tag as string) == _selectedGlyph;
            btn.Background = active ? activeBg : normalBg;
            btn.Foreground = active ? activeFg : normalFg;
        }
    }

    private void Save_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(SkillName) || string.IsNullOrWhiteSpace(SkillPrompt))
            return;
        DialogResult = true;
        Close();
    }

    private void Cancel_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }
}
