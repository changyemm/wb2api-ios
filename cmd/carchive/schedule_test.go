package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"github.com/misakano7545/workbuddy2api-panel/internal/livecfg"
	"github.com/misakano7545/workbuddy2api-panel/internal/scheduler"
)

func TestMobileScheduleSaveAndRestart(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	initial, err := loadMobileSchedule(path)
	if err != nil || !reflect.DeepEqual(initial, defaultMobileSchedule()) {
		t.Fatalf("initial schedule = %+v, err = %v", initial, err)
	}
	live := livecfg.New(livecfg.Snapshot{APIKey: "existing"})
	sch := scheduler.New(scheduler.Config{MobileSchedule: true})
	save := func(body string) error {
		_, err := saveMobileConfig([]byte(body), path, filepath.Join(dir, "api_key.txt"), live, &initial, sch)
		return err
	}
	if err := save(`{"schedule":{"activity_enabled":true,"growth_enabled":true,"future_id":9007199254740993},"other":{"preserve":true}}`); err != nil {
		t.Fatal(err)
	}
	if err := save(`{"schedule":{"activity_enabled":false,"activity_hours":[0]}}`); err != nil {
		t.Fatal(err)
	}
	if initial.ActivityEnabled || !sch.GrowthEnabled() || !reflect.DeepEqual(initial.ActivityHours, []int{0}) {
		t.Fatalf("partial update lost effective values: %+v", initial)
	}
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	for _, invalid := range []string{
		`{"schedule":{"balance_refresh_enabled":false}}`, `{"schedule":{"window_probe_enabled":false}}`,
		`{"schedule":{"balance_refresh_minutes":6}}`, `{"schedule":{"activity_hours":[null]}}`,
		`{"schedule":{"task_sweep_minutes":999999999999999}}`, `{"schedule":{"activity_enabled":null}}`,
	} {
		if err := save(invalid); err == nil {
			t.Fatalf("accepted %s", invalid)
		}
	}
	after, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(before, after) {
		t.Fatalf("rejected save changed disk: %v", err)
	}
	cfg, err := readMobileConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	fields := cfg["schedule"].(map[string]any)
	fields["balance_refresh_enabled"] = false
	fields["balance_refresh_minutes"] = 10
	fields["window_probe_enabled"] = nil
	delete(fields, "task_sweep_enabled")
	if err := writeMobileConfig(path, cfg); err != nil {
		t.Fatal(err)
	}
	got, err := loadMobileSchedule(path)
	if err != nil || !reflect.DeepEqual(got, initial) {
		t.Fatalf("restart schedule = %+v, want %+v, err = %v", got, initial, err)
	}
	cfg, err = readMobileConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	fields = cfg["schedule"].(map[string]any)
	if fields["task_sweep_enabled"] != false || fields["future_id"] != json.Number("9007199254740993") || cfg["other"].(map[string]any)["preserve"] != true {
		t.Fatal("migration lost explicit false or unknown fields")
	}
}

func TestFailedMobileSaveKeepsKeyAndSchedule(t *testing.T) {
	t.Setenv("WB2A_API_KEY", "")
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	keyFile := filepath.Join(dir, "api_key.txt")
	initial, err := loadMobileSchedule(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(keyFile, []byte("existing\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(path+".bak", 0700); err != nil {
		t.Fatal(err)
	}
	live := livecfg.New(livecfg.Snapshot{APIKey: "existing"})
	sch := scheduler.New(scheduler.Config{MobileSchedule: true})
	initial.apply(sch)
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	_, err = saveMobileConfig([]byte(`{"api_key":"replacement","schedule":{"growth_enabled":true}}`), path, keyFile, live, &initial, sch)
	if err == nil {
		t.Fatal("expected config backup to fail")
	}
	after, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(before, after) {
		t.Fatalf("failed save changed config: %v", err)
	}
	key, err := os.ReadFile(keyFile)
	if err != nil || string(key) != "existing\n" || live.Load().APIKey != "existing" || initial.GrowthEnabled || sch.GrowthEnabled() {
		t.Fatal("failed save changed key or enabled growth")
	}
}
