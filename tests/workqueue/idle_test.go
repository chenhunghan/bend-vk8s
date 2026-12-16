package workqueue

import (
	"sync"
	"testing"
	"time"
)

func waitMetric(t *testing.T, ready func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !ready() {
		if time.Now().After(deadline) {
			t.Fatal("timed out waiting for queue metrics")
		}
		time.Sleep(time.Millisecond)
	}
}

func parked(q *Typed[int]) bool {
	q.cond.L.Lock()
	defer q.cond.L.Unlock()
	return q.metricsParked
}

func TestVK8SIdleMetrics(t *testing.T) {
	mp := &testMetricsProvider{}
	q := newQueueWithConfig(TypedQueueConfig[int]{Name: "idle", MetricsProvider: mp}, time.Millisecond)
	defer q.ShutDown()
	waitMetric(t, func() bool { return parked(q) })
	for cycle := 0; cycle < 3; cycle++ {
		q.Add(1)
		q.Add(2)
		if !parked(q) {
			t.Fatal("queued work is not in progress")
		}
		for _, want := range []int{1, 2} {
			if got, stop := q.Get(); stop || got != want {
				t.Fatal(got, stop)
			}
		}
		q.Done(1)
		waitMetric(t, func() bool { return mp.unfinished.gaugeValue() > 0 && mp.longest.gaugeValue() > 0 })
		if parked(q) {
			t.Fatal("parked with one active worker")
		}
		q.Done(2)
		waitMetric(t, func() bool { return parked(q) })
		if mp.unfinished.gaugeValue() != 0 || mp.longest.gaugeValue() != 0 {
			t.Fatal("stale gauges")
		}
	}
	q.Add(3)
	q.ShutDown()
	if item, stop := q.Get(); stop || item != 3 || !parked(q) {
		t.Fatal("draining restarted the ticker")
	}
	q.Done(3)
}

func TestVK8SIdleMetricsShutdown(t *testing.T) {
	for i := 0; i < 50; i++ {
		q := newQueueWithConfig(TypedQueueConfig[int]{Name: "race", MetricsProvider: &testMetricsProvider{}}, time.Millisecond)
		waitMetric(t, func() bool { return parked(q) })
		q.Add(i)
		var wg sync.WaitGroup
		wg.Go(func() {
			if item, stop := q.Get(); !stop {
				q.Done(item)
			}
		})
		wg.Go(q.ShutDownWithDrain)
		wg.Wait()
	}
}
