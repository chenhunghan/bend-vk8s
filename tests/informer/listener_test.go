package cache

import (
	"testing"
	"testing/synctest"
)

func TestVK8SListenerQueue(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		informer := NewSharedIndexInformer(nil, nil, 0, nil)
		handle, err := informer.AddEventHandler(ResourceEventHandlerFuncs{})
		if err != nil {
			t.Fatal(err)
		}
		listener := handle.(*processorListener)
		if n := listener.pendingNotifications.Cap(); n != 0 {
			t.Fatalf("idle capacity %d", n)
		}
		go listener.pop()
		defer close(listener.addCh)
		listener.add(0)
		synctest.Wait()
		if listener.pendingNotifications.Cap() != 0 {
			t.Fatal("first notification allocated a queue")
		}
		// Withhold the reader until the queue has grown past the old 1024 slots.
		const burst = 4097
		for i := 1; i < burst; i++ {
			listener.add(i)
		}
		synctest.Wait()
		if n := listener.pendingNotificationsLength.Load(); n != burst-1 {
			t.Fatalf("queued %d", n)
		}
		for i := 0; i < burst; i++ {
			if v := <-listener.nextCh; v != i {
				t.Fatalf("got %v at position %d", v, i)
			}
		}
		synctest.Wait()
		if listener.pendingNotificationsLength.Load() != 0 {
			t.Fatal("queue did not drain")
		}
	})
}

func BenchmarkVK8SListener(b *testing.B) {
	informer := NewSharedIndexInformer(nil, nil, 0, nil)
	b.ReportAllocs()
	for b.Loop() {
		h, err := informer.AddEventHandler(ResourceEventHandlerFuncs{})
		if err != nil {
			b.Fatal(err)
		}
		if err := informer.RemoveEventHandler(h); err != nil {
			b.Fatal(err)
		}
	}
}
