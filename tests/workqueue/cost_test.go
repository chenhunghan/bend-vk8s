package workqueue

import (
	"fmt"
	"os"
	"runtime"
	"sync/atomic"
	"testing"
	"time"
)

// Count one gauge per update. This also runs against the original queue.
type countedGauge struct{ calls atomic.Uint64 }

func (g *countedGauge) Set(float64) { g.calls.Add(1) }

type countedProvider struct {
	testMetricsProvider
	gauge countedGauge
}

func (p *countedProvider) NewUnfinishedWorkSecondsMetric(string) SettableGaugeMetric { return &p.gauge }

func TestVK8SQueueIdleCost(t *testing.T) {
	if os.Getenv("VK8S_QUEUE_COST") == "" {
		t.Skip("set VK8S_QUEUE_COST to measure idle updates")
	}
	mp := &countedProvider{}
	queues := make([]*Typed[int], 128)
	start := runtime.NumGoroutine()
	for i := range queues {
		q := NewTypedWithConfig(TypedQueueConfig[int]{Name: fmt.Sprint(i), MetricsProvider: mp})
		queues[i] = q
		defer q.ShutDown()
		q.Add(i)
		item, _ := q.Get()
		q.Done(item)
	}
	time.Sleep(time.Second)
	runtime.GC()
	before := mp.gauge.calls.Load()
	workers := runtime.NumGoroutine() - start
	time.Sleep(6 * time.Second)
	t.Logf("queues=%d idle goroutines=%d updates=%d", len(queues), workers, mp.gauge.calls.Load()-before)
}
