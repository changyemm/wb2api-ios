package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"time"

	"github.com/misakano7545/workbuddy2api-panel/internal/safefile"
	"github.com/misakano7545/workbuddy2api-panel/internal/scheduler"
)

// mobileSchedule uses the upstream panel's field names and phone-specific defaults.
type mobileSchedule struct {
	CheckinEnabled         bool   `json:"checkin_enabled"`
	TravelEnabled          bool   `json:"travel_enabled"`
	ActivityEnabled        bool   `json:"activity_enabled"`
	WebActivityEnabled     bool   `json:"web_activity_enabled"`
	KeepaliveEnabled       bool   `json:"keepalive_enabled"`
	GrowthEnabled          bool   `json:"growth_enabled"`
	TaskSweepEnabled       bool   `json:"task_sweep_enabled"`
	CheckinHours           []int  `json:"checkin_hours"`
	TravelHours            []int  `json:"travel_hours"`
	ActivityHours          []int  `json:"activity_hours"`
	GrowthHours            []int  `json:"growth_hours"`
	KeepaliveHours         []int  `json:"keepalive_hours"`
	KeepaliveRefreshWindow string `json:"keepalive_refresh_window"`
	TaskSweepMinutes       int    `json:"task_sweep_minutes"`
	BalanceRefreshEnabled  bool   `json:"balance_refresh_enabled"`
	BalanceRefreshMinutes  int    `json:"balance_refresh_minutes"`
	WindowProbeEnabled     bool   `json:"window_probe_enabled"`
}

func defaultMobileSchedule() mobileSchedule {
	return mobileSchedule{
		CheckinEnabled: false,
		TravelEnabled: false,
		ActivityEnabled: false,
		WebActivityEnabled: false,
		GrowthEnabled: false,
		KeepaliveEnabled: false,
		TaskSweepEnabled: false,
		CheckinHours: []int{9, 21},
		TravelHours: []int{9, 21},
		ActivityHours: []int{10},
		GrowthHours: []int{11},
		KeepaliveHours: []int{22},
		KeepaliveRefreshWindow: "720h",
		TaskSweepMinutes: 15,
		BalanceRefreshEnabled: true,
		BalanceRefreshMinutes: 5,
		WindowProbeEnabled: true,
	}
}

func readMobileConfig(path string) (map[string]any, error) {
	b, err := safefile.Read(path, nil)
	if os.IsNotExist(err) {
		return make(map[string]any), nil
	}
	if err != nil {
		return nil, err
	}
	return decodeMobileConfig(b)
}

func decodeMobileConfig(b []byte) (map[string]any, error) {
	var m map[string]any
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.UseNumber()
	if !json.Valid(b) {
		return nil, fmt.Errorf("配置 JSON 无效")
	}
	if err := dec.Decode(&m); err != nil {
		return nil, err
	}
	if m == nil {
		return nil, fmt.Errorf("配置必须是对象")
	}
	return m, nil
}

func writeMobileConfig(path string, config map[string]any) error {
	b, err := json.MarshalIndent(config, "", "  ")
	if err != nil {
		return err
	}
	return safefile.WriteKeep(path, b, 0o600)
}

// prepareMobileSchedule fills missing fields in-place, preserving other sections and unknown keys.
// Old panels accepted these values without applying them. Repair their effective values on upgrade.
func prepareMobileSchedule(cfg map[string]any, upgrade bool) (mobileSchedule, bool, error) {
	defaults := defaultMobileSchedule()
	raw, exists := cfg["schedule"]
	fields, ok := raw.(map[string]any)
	if !exists {
		fields = map[string]any{}
		cfg["schedule"] = fields
	} else if !ok {
		return defaults, false, fmt.Errorf("schedule 必须是对象")
	}
	encoded, _ := json.Marshal(defaults)
	base, _ := decodeMobileConfig(encoded)
	changed := false
	for key, value := range base {
		old, exists := fields[key]
		if !exists || (upgrade && fixedMobileScheduleField(key) && old != value) {
			fields[key] = value
			changed = true
		} else if old == nil {
			return defaults, false, fmt.Errorf("schedule.%s 不能为空", key)
		}
	}
	encoded, err := json.Marshal(fields)
	var result mobileSchedule
	if err == nil {
		err = json.Unmarshal(encoded, &result)
	}
	if err != nil {
		return defaults, false, fmt.Errorf("schedule 字段类型错误: %w", err)
	}
	if !result.BalanceRefreshEnabled || result.BalanceRefreshMinutes != 5 || !result.WindowProbeEnabled {
		return defaults, false, fmt.Errorf("手机端余额刷新固定每 5 分钟，额度窗口探针常开")
	}
	for name, hours := range map[string][]int{"checkin_hours": result.CheckinHours, "travel_hours": result.TravelHours, "activity_hours": result.ActivityHours, "growth_hours": result.GrowthHours, "keepalive_hours": result.KeepaliveHours} {
		if len(hours) == 0 {
			return defaults, false, fmt.Errorf("schedule.%s 至少需要一个时点", name)
		}
		rawHours, _ := fields[name].([]any)
		for i, hour := range hours {
			if i < len(rawHours) && rawHours[i] == nil {
				return defaults, false, fmt.Errorf("schedule.%s 的小时不能为空", name)
			}
			if hour < 0 || hour > 23 {
				return defaults, false, fmt.Errorf("schedule.%s 的小时必须是 0–23", name)
			}
		}
	}
	if d, err := time.ParseDuration(result.KeepaliveRefreshWindow); err != nil || d <= 0 {
		return defaults, false, fmt.Errorf("schedule.keepalive_refresh_window 必须为正时长")
	}
	if result.TaskSweepMinutes <= 0 || int64(result.TaskSweepMinutes) > math.MaxInt64/int64(time.Minute) {
		return defaults, false, fmt.Errorf("schedule.task_sweep_minutes 必须为有效的正整数分钟")
	}
	return result, changed, nil
}

func fixedMobileScheduleField(key string) bool {
	switch key {
	case "balance_refresh_enabled", "balance_refresh_minutes", "window_probe_enabled":
		return true
	}
	return false
}

func loadMobileSchedule(path string) (mobileSchedule, error) {
	cfg, err := readMobileConfig(path)
	if err != nil {
		return defaultMobileSchedule(), err
	}
	schedule, changed, err := prepareMobileSchedule(cfg, true)
	if err == nil && changed {
		err = writeMobileConfig(path, cfg)
	}
	return schedule, err
}

func (s mobileSchedule) apply(sch *scheduler.Scheduler) {
	sch.Reconfigure(scheduler.ScheduleParams{
		CheckinHours: s.CheckinHours, TravelHours: s.TravelHours, KeepaliveHours: s.KeepaliveHours,
		ActivityHours: s.ActivityHours, GrowthHours: s.GrowthHours,
		CheckinDisabled: !s.CheckinEnabled, TravelDisabled: !s.TravelEnabled, KeepaliveDisabled: !s.KeepaliveEnabled,
		ActivityDisabled: !s.ActivityEnabled, WebActivityDisabled: !s.WebActivityEnabled, GrowthDisabled: !s.GrowthEnabled,
	})
	window, _ := time.ParseDuration(s.KeepaliveRefreshWindow)
	sch.SetKeepaliveRefreshWindow(window)
	sch.SetTaskSweepInterval(s.sweepInterval())
}

func (s mobileSchedule) sweepInterval() time.Duration {
	if !s.TaskSweepEnabled {
		return 0
	}
	return time.Duration(s.TaskSweepMinutes) * time.Minute
}
