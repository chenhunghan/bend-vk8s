package workqueue

import (
	"sync"
	"testing"
	"time"
)

func TestVK8SDelayImmediate(t *testing.T) {
	q := NewTypedDelayingQueue[int]().(*delayingType[int])
	defer q.ShutDown()
	for i, delay := range []time.Duration{0, -time.Second} {
		q.AddAfter(i, delay)
		if q.Len() != 1 {
			t.Fatal("missing immediate item")
		}
		item, stop := q.Get()
		if stop || item != i {
			t.Fatal(item, stop)
		}
		q.Done(item)
	}
	q.ShutDown()
	q.AddAfter(2, time.Second)
	if q.heartbeat != nil || q.waitingForAddCh != nil {
		t.Fatal("started delay worker without delayed work")
	}
}

func TestVK8SDelayFirstUse(t *testing.T) {
	q := NewTypedDelayingQueue[int]()
	defer q.ShutDown()
	var wg sync.WaitGroup
	const count = 32
	const delay = 30 * time.Millisecond
	start := time.Now()
	for i := range count {
		wg.Go(func() {
			q.AddAfter(i, time.Hour)
			q.AddAfter(i, delay)
		})
	}
	wg.Wait()
	waitMetric(t, func() bool { return q.Len() == count })
	seen := map[int]bool{}
	for range count {
		item, stop := q.Get()
		if stop || item < 0 || item >= count || seen[item] || time.Since(start) < delay {
			t.Fatal(item, stop)
		}
		seen[item] = true
		q.Done(item)
	}
}

func TestVK8SDelayShutdown(t *testing.T) {
	for range 100 {
		q := NewTypedDelayingQueue[int]()
		var wg sync.WaitGroup
		gate := make(chan struct{})
		for i := range 8 {
			wg.Go(func() { <-gate; q.AddAfter(i, time.Hour) })
		}
		wg.Go(func() { <-gate; q.ShutDown() })
		close(gate)
		wg.Wait()
		if _, stop := q.Get(); !stop {
			t.Fatal("queue still open")
		}
	}
}
