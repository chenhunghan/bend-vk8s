// Run in the generated Kine module with tests/kine_watch.sh.
package sqllog

import (
	"context"
	"fmt"
	"testing"
	"testing/synctest"

	"github.com/k3s-io/kine/pkg/server"
)

// Feed the real SQLLog.Watch path at the poller's output, without
// opening a database. Drop the bootstrap subscriber before the test.
func vk8sLog(t testing.TB) (*SQLLog, chan server.Events) {
	t.Helper()
	s := &SQLLog{}
	input := make(chan server.Events)
	ctx, cancel := context.WithCancel(context.Background())
	sub, err := s.broadcaster.Subscribe(ctx, func() (chan server.Events, error) { return input, nil })
	cancel()
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := <-sub; ok {
		t.Fatal("canceled subscription still open")
	}
	return s, input
}

func change(key string, rev int64) *server.Event {
	return &server.Event{KV: &server.KeyValue{Key: key, ModRevision: rev}}
}

func TestVK8SFilter(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		s, input := vk8sLog(t)
		ctx, cancel := context.WithCancel(t.Context())
		exact := s.Watch(ctx, "/pods/a")
		prefix := s.Watch(t.Context(), "/pods/")
		a, b := change("/pods/a", 2), change("/pods/ab", 3)
		b.Delete = true
		input <- server.Events{change("/pods", 1), a, b, change("/nodes/a", 4)}
		input <- server.Events{change("/pods/a/sub", 5)}
		synctest.Wait()
		got := <-exact
		if len(got) != 1 || got[0] != a || len(exact) != 0 {
			t.Fatalf("exact match %v, queued %d", got, len(exact))
		}
		got[0] = nil
		if first := <-prefix; len(first) != 2 || first[0] != a || first[1] != b {
			t.Fatalf("prefix order or aliasing %v", first)
		}
		if second := <-prefix; len(second) != 1 || second[0].KV.ModRevision != 5 {
			t.Fatalf("batch boundary %v", second)
		}
		cancel()
		synctest.Wait()
		if _, ok := <-exact; ok {
			t.Fatal("canceled exact watch still open")
		}
		input <- server.Events{a}
		close(input)
		if last := <-prefix; len(last) != 1 || last[0] != a {
			t.Fatalf("last batch %v", last)
		}
		if _, ok := <-prefix; ok {
			t.Fatal("prefix still open after poller stopped")
		}
	})
}

func TestVK8SSlowWatch(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		s, input := vk8sLog(t)
		slow := s.Watch(t.Context(), "a")
		other := s.Watch(t.Context(), "b")
		for i := 1; i <= 202; i++ {
			input <- server.Events{change("a", int64(i))}
		}
		synctest.Wait()
		input <- server.Events{change("b", 203)}
		if got := <-other; len(got) != 1 || got[0].KV.ModRevision != 203 {
			t.Fatalf("unrelated watch lost its event %v", got)
		}
		for i := 1; i <= 201; i++ {
			if got := <-slow; len(got) != 1 || got[0].KV.ModRevision != int64(i) {
				t.Fatalf("queued batch %d = %v", i, got)
			}
		}
		if _, ok := <-slow; ok {
			t.Fatal("full watch was not disconnected")
		}
		close(input)
	})
}

// Deliver one revision at a time to a rotating set of disjoint watches.
// A dropped or reordered batch fails the benchmark.
func BenchmarkVK8SWatch(b *testing.B) {
	s, input := vk8sLog(b)
	const n = 128
	var watches [n]<-chan server.Events
	var batches [n]server.Events
	for i := range n {
		key := fmt.Sprintf("/registry/%03d/", i)
		watches[i] = s.Watch(b.Context(), key)
		batches[i] = server.Events{change(key+"object", int64(i+1))}
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		j := i % n
		input <- batches[j]
		if got := <-watches[j]; len(got) != 1 || got[0] != batches[j][0] {
			b.Fatalf("dispatch %d = %v", i, got)
		}
	}
	b.StopTimer()
	close(input)
	for _, watch := range watches {
		if _, ok := <-watch; ok {
			b.Fatal("unexpected extra batch")
		}
	}
}
