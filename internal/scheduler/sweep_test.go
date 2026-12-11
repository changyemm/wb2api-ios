package scheduler

import (
	"context"
	"testing"
	"testing/synctest"
	"time"
)

func TestSweepPauseRearmAndShutdown(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		runs := 0
		s := New(Config{SweepRunner: func() (int, string) {
			runs++
			return 0, ""
		}})
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		done := s.StartTaskSweep(ctx, 0)
		advance := func(d time.Duration, want int) {
			t.Helper()
			time.Sleep(d)
			synctest.Wait()
			if runs != want {
				t.Fatalf("after %s: runs = %d, want %d", d, runs, want)
			}
		}
		advance(time.Hour, 0)
		s.SetTaskSweepInterval(time.Minute)
		advance(45*time.Second, 0)
		s.SetTaskSweepInterval(time.Minute) // Same value must preserve the deadline.
		advance(16*time.Second, 1)
		s.SetTaskSweepInterval(time.Hour)
		advance(2*time.Minute, 1)
		s.SetTaskSweepInterval(0)
		advance(2*time.Hour, 1)
		s.SetTaskSweepInterval(time.Minute)
		advance(61*time.Second, 2)
		s.SetTaskSweepInterval(0)
		synctest.Wait()
		cancel()
		<-done
	})
}
