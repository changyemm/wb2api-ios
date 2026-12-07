package scheduler

import (
	"context"
	"log"

	"github.com/misakano7545/workbuddy2api-panel/internal/logfmt"
)

// Both checks use the activity hours. Each can run on its own.
func (s *Scheduler) inspectMobileActivity(ctx context.Context) {
	for _, st := range s.cfg.Pool.List() {
		s.schedMu.Lock()
		streak, web := !s.cfg.ActivityDisabled, !s.cfg.WebActivityDisabled
		s.schedMu.Unlock()
		if ctx.Err() != nil || (!streak && !web) {
			return
		}
		if st.Disabled {
			continue
		}
		a := s.cfg.Pool.AuthByUID(st.UID)
		if a == nil || !a.SupportsPersonalGrowth() || a.AccessTokenValue() == "" {
			continue
		}
		label := logfmt.Label(a.UID, a.Nickname)
		if streak {
			days, err := s.cfg.Upstream.GrowthStreak(a)
			if err != nil {
				log.Printf("WARN: 连登核对 %s: %v", label, err)
			} else {
				log.Printf("连登核对 %s: 服务端记录 %d 天", label, days)
			}
		}
		if web && a.IsGlobal() && ctx.Err() == nil {
			rows, err := s.cfg.Upstream.ListWebConversations(ctx, a)
			if err != nil {
				log.Printf("WARN: 网页活跃核对 %s: %v", label, err)
			} else {
				log.Printf("网页活跃核对 %s: 会话列表首页 %d 条", label, len(rows))
			}
		}
	}
}
