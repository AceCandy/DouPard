package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type SkillBehavior string

const (
	BehaviorAIPrompt  SkillBehavior = "ai_prompt"
	BehaviorTranslate SkillBehavior = "translate"
	BehaviorSpeak     SkillBehavior = "speak"
	BehaviorCopy      SkillBehavior = "copy"
)

type SelectionSkill struct {
	ID             string        `json:"id"`
	Name           string        `json:"name"`
	Icon           string        `json:"icon"`
	PromptTemplate string        `json:"prompt_template"`
	Behavior       SkillBehavior `json:"behavior"`
	Enabled        bool          `json:"enabled"`
	BuiltIn        bool          `json:"built_in"`
}

func (s SelectionSkill) PopoverTitle() string {
	switch s.ID {
	case "ask_doubao":
		return "这里是我的回答"
	case "translate":
		return "这里是我的翻译"
	case "explain":
		return "这里是我的解释"
	case "summarize":
		return "这里是我的总结"
	case "search":
		return "AI 搜索结果"
	case "polish":
		return "这里是我的润色"
	default:
		return s.Name
	}
}

func (s SelectionSkill) BuildPrompt(text, targetLang string) string {
	if s.ID == "translate" || s.Behavior == BehaviorTranslate {
		switch targetLang {
		case "英文":
			return "请将以下内容翻译为地道自然的英文，仅输出译文：\n\n" + text
		case "中文":
			return "请将以下内容翻译为流畅准确的中文，仅输出译文：\n\n" + text
		default:
			return "请将以下内容准确翻译为中文（若原文已是中文则翻译为英文），保持原意流畅自然，直接输出译文：\n\n" + text
		}
	}
	if strings.Contains(s.PromptTemplate, "{selection}") {
		return strings.ReplaceAll(s.PromptTemplate, "{selection}", text)
	}
	if strings.TrimSpace(s.PromptTemplate) == "" {
		return text
	}
	return s.PromptTemplate + "\n\n" + text
}

func defaultSkills() []SelectionSkill {
	return []SelectionSkill{
		{ID: "ask_doubao", Name: "问问豆包", Icon: "sparkles", PromptTemplate: "{selection}", Behavior: BehaviorAIPrompt, Enabled: true, BuiltIn: true},
		{ID: "translate", Name: "翻译", Icon: "translate", PromptTemplate: "请将以下内容准确翻译为中文（若原文已是中文则翻译为英文）：\n\n{selection}", Behavior: BehaviorTranslate, Enabled: true, BuiltIn: true},
		{ID: "explain", Name: "解释", Icon: "lightbulb", PromptTemplate: "请用清晰简洁的中文解释以下内容的含义、要点与语境：\n\n{selection}", Behavior: BehaviorAIPrompt, Enabled: true, BuiltIn: true},
		{ID: "summarize", Name: "总结", Icon: "summarize", PromptTemplate: "请简明扼要地总结以下内容的核心要点：\n\n{selection}", Behavior: BehaviorAIPrompt, Enabled: true, BuiltIn: true},
		{ID: "search", Name: "AI 搜索", Icon: "globe", PromptTemplate: "请结合最新背景信息，全面检索并梳理以下主题的核心事实、来源与关键结论：\n\n{selection}", Behavior: BehaviorAIPrompt, Enabled: true, BuiltIn: true},
		{ID: "polish", Name: "润色", Icon: "wand", PromptTemplate: "请帮我润色优化以下文字，使其表达更流畅自然，直接给出润色结果：\n\n{selection}", Behavior: BehaviorAIPrompt, Enabled: true, BuiltIn: true},
		{ID: "read", Name: "朗读", Icon: "speaker", PromptTemplate: "", Behavior: BehaviorSpeak, Enabled: true, BuiltIn: true},
		{ID: "copy", Name: "复制", Icon: "copy", PromptTemplate: "", Behavior: BehaviorCopy, Enabled: true, BuiltIn: true},
	}
}

type DisabledApp struct {
	ProcessName string `json:"process_name"`
	DisplayName string `json:"display_name"`
}

type UserProfile struct {
	UserID    string `json:"user_id"`
	Nickname  string `json:"nickname"`
	AvatarURL string `json:"avatar_url"`
}

func (u UserProfile) LoggedIn() bool {
	return strings.TrimSpace(u.UserID) != "" && u.UserID != "0"
}

type PersistedConfig struct {
	Enabled                bool             `json:"enabled"`
	ToolbarAppearanceIndex int              `json:"toolbar_appearance_index"` // 0 = 直观, 1 = 极简
	AutoCopy               bool             `json:"auto_copy"`
	AutoCheckInOnLaunch    bool             `json:"auto_checkin_on_launch"`
	ToolbarAutoHideSeconds float64          `json:"toolbar_auto_hide_seconds"`
	LastCheckInDay         string           `json:"last_checkin_day"`
	Skills                 []SelectionSkill `json:"skills"`
	DisabledApps           []DisabledApp    `json:"disabled_apps"`
}

type Store struct {
	mu         sync.RWMutex
	configPath string

	Enabled                bool
	ToolbarAppearanceIndex int // 0 = 直观, 1 = 极简
	AutoCopy               bool
	AutoCheckInOnLaunch    bool
	ToolbarAutoHideSeconds float64
	LastCheckInDay         string
	Skills                 []SelectionSkill
	DisabledApps           []DisabledApp

	EngineReady   bool
	Profile       UserProfile
	CreditSummary string
	CheckedIn     bool
	CheckingIn    bool
	CheckInMsg    string
	Logs          []string
}

func newStore() *Store {
	cfgDir, err := os.UserConfigDir()
	if err != nil || cfgDir == "" {
		cfgDir = os.TempDir()
	}
	dir := filepath.Join(cfgDir, "DouPard")
	_ = os.MkdirAll(dir, 0o755)

	s := &Store{
		configPath:             filepath.Join(dir, "config.json"),
		Enabled:                true,
		ToolbarAppearanceIndex: 0,
		AutoCopy:               false,
		AutoCheckInOnLaunch:    true,
		ToolbarAutoHideSeconds: 6,
		Skills:                 defaultSkills(),
		CreditSummary:          "—",
		CheckInMsg:             "未签到",
	}
	s.load()
	return s
}

func todayKey() string {
	return time.Now().Format("2006-01-02")
}

func (s *Store) load() {
	data, err := os.ReadFile(s.configPath)
	if err != nil {
		return
	}
	var cfg PersistedConfig
	if err := json.Unmarshal(data, &cfg); err != nil {
		return
	}
	s.Enabled = cfg.Enabled
	s.ToolbarAppearanceIndex = cfg.ToolbarAppearanceIndex
	if s.ToolbarAppearanceIndex < 0 || s.ToolbarAppearanceIndex > 1 {
		s.ToolbarAppearanceIndex = 0
	}
	s.AutoCopy = cfg.AutoCopy
	s.AutoCheckInOnLaunch = cfg.AutoCheckInOnLaunch
	s.ToolbarAutoHideSeconds = cfg.ToolbarAutoHideSeconds
	if s.ToolbarAutoHideSeconds < 3 || s.ToolbarAutoHideSeconds > 15 {
		s.ToolbarAutoHideSeconds = 6
	}
	s.LastCheckInDay = cfg.LastCheckInDay
	if len(cfg.Skills) > 0 {
		s.Skills = cfg.Skills
	}
	s.DisabledApps = cfg.DisabledApps
	if s.LastCheckInDay == todayKey() {
		s.CheckedIn = true
		s.CheckInMsg = "今日已签到"
	}
}

func (s *Store) Save() {
	s.mu.RLock()
	cfg := PersistedConfig{
		Enabled:                s.Enabled,
		ToolbarAppearanceIndex: s.ToolbarAppearanceIndex,
		AutoCopy:               s.AutoCopy,
		AutoCheckInOnLaunch:    s.AutoCheckInOnLaunch,
		ToolbarAutoHideSeconds: s.ToolbarAutoHideSeconds,
		LastCheckInDay:         s.LastCheckInDay,
		Skills:                 append([]SelectionSkill(nil), s.Skills...),
		DisabledApps:           append([]DisabledApp(nil), s.DisabledApps...),
	}
	s.mu.RUnlock()

	if data, err := json.MarshalIndent(cfg, "", "  "); err == nil {
		_ = os.WriteFile(s.configPath, data, 0o644)
	}
}

func (s *Store) PrimaryToolbarSkills() []SelectionSkill {
	var out []SelectionSkill
	for _, sk := range s.Skills {
		if sk.Enabled {
			out = append(out, sk)
			if len(out) == 4 {
				break
			}
		}
	}
	return out
}

func (s *Store) OverflowToolbarSkills() []SelectionSkill {
	var out []SelectionSkill
	seen := 0
	for _, sk := range s.Skills {
		if sk.Enabled {
			seen++
			if seen > 4 {
				out = append(out, sk)
			}
		}
	}
	return out
}

func (s *Store) ReorderSkill(fromID, toID string) {
	if fromID == "" || toID == "" || fromID == toID {
		return
	}
	fromIdx, toIdx := -1, -1
	for i, sk := range s.Skills {
		if sk.ID == fromID {
			fromIdx = i
		}
		if sk.ID == toID {
			toIdx = i
		}
	}
	if fromIdx < 0 || toIdx < 0 || fromIdx == toIdx {
		return
	}
	item := s.Skills[fromIdx]
	s.Skills = append(s.Skills[:fromIdx], s.Skills[fromIdx+1:]...)
	if toIdx > len(s.Skills) {
		toIdx = len(s.Skills)
	}
	s.Skills = append(s.Skills[:toIdx], append([]SelectionSkill{item}, s.Skills[toIdx:]...)...)
	s.Save()
}

func (s *Store) ToggleSkill(id string) {
	enabledCount := 0
	for _, sk := range s.Skills {
		if sk.Enabled {
			enabledCount++
		}
	}
	for i := range s.Skills {
		if s.Skills[i].ID == id {
			if s.Skills[i].Enabled && enabledCount <= 1 {
				return
			}
			s.Skills[i].Enabled = !s.Skills[i].Enabled
			s.Save()
			return
		}
	}
}

func (s *Store) SaveCustomSkill(existingID, name, icon, prompt string) {
	name = strings.TrimSpace(name)
	prompt = strings.TrimSpace(prompt)
	if name == "" || prompt == "" {
		return
	}
	if existingID != "" {
		for i := range s.Skills {
			if s.Skills[i].ID == existingID {
				s.Skills[i].Name = name
				s.Skills[i].Icon = icon
				s.Skills[i].PromptTemplate = prompt
				s.Save()
				return
			}
		}
	}
	created := SelectionSkill{
		ID:             fmt.Sprintf("custom_%d", time.Now().UnixNano()%100000000),
		Name:           name,
		Icon:           icon,
		PromptTemplate: prompt,
		Behavior:       BehaviorAIPrompt,
		Enabled:        true,
		BuiltIn:        false,
	}
	idx := 4
	if idx > len(s.Skills) {
		idx = len(s.Skills)
	}
	s.Skills = append(s.Skills[:idx], append([]SelectionSkill{created}, s.Skills[idx:]...)...)
	s.Save()
}

func (s *Store) DeleteSkill(id string) {
	for i, sk := range s.Skills {
		if sk.ID == id && !sk.BuiltIn {
			s.Skills = append(s.Skills[:i], s.Skills[i+1:]...)
			s.Save()
			return
		}
	}
}

func (s *Store) IsAppDisabled(procName string) bool {
	if strings.TrimSpace(procName) == "" {
		return false
	}
	for _, a := range s.DisabledApps {
		if strings.EqualFold(a.ProcessName, procName) {
			return true
		}
	}
	return false
}

func (s *Store) DisableApp(procName, displayName string) {
	procName = strings.TrimSpace(procName)
	if procName == "" || s.IsAppDisabled(procName) {
		return
	}
	if strings.TrimSpace(displayName) == "" {
		displayName = procName
	}
	s.DisabledApps = append(s.DisabledApps, DisabledApp{
		ProcessName: procName,
		DisplayName: displayName,
	})
	s.Log("已在「" + displayName + "」中禁用划词")
	s.Save()
}

func (s *Store) EnableApp(procName string) {
	for i, a := range s.DisabledApps {
		if strings.EqualFold(a.ProcessName, procName) {
			s.DisabledApps = append(s.DisabledApps[:i], s.DisabledApps[i+1:]...)
			s.Save()
			return
		}
	}
}

func (s *Store) MarkCheckedIn(msg string) {
	s.LastCheckInDay = todayKey()
	s.CheckedIn = true
	if msg == "" {
		msg = "今日已签到"
	}
	s.CheckInMsg = msg
	s.Save()
}

func (s *Store) Log(msg string) {
	entry := fmt.Sprintf("[%s] %s", time.Now().Format("15:04:05"), msg)
	s.mu.Lock()
	s.Logs = append(s.Logs, entry)
	if len(s.Logs) > 120 {
		s.Logs = s.Logs[len(s.Logs)-120:]
	}
	s.mu.Unlock()
}

func (s *Store) LogsSnapshot() []string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]string, len(s.Logs))
	copy(out, s.Logs)
	return out
}

func (s *Store) ClearLogs() {
	s.mu.Lock()
	s.Logs = nil
	s.mu.Unlock()
}
