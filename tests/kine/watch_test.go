// Run in the generated Kine module with tests/kine_watch.sh.
package server

import (
	"context"
	"io"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	pb "go.etcd.io/etcd/api/v3/etcdserverpb"
)

// Exercise the real stream loop using an idle storage backend and a
// controllable in-memory transport. Fake time advances only at quiescence.
type idleBackend struct {
	Backend
	revisions atomic.Int64
}

func (b *idleBackend) CurrentRevision(context.Context) (int64, error) {
	b.revisions.Add(1)
	return 42, nil
}
func (*idleBackend) WaitForSyncTo(int64) {}
func (*idleBackend) Watch(ctx context.Context, key string, rev int64) WatchResult {
	events := make(chan []*Event)
	context.AfterFunc(ctx, func() { close(events) })
	return WatchResult{Events: events}
}

type watchPipe struct {
	pb.Watch_WatchServer
	ctx      context.Context
	requests chan *pb.WatchRequest
	replies  chan *pb.WatchResponse
}

func (s *watchPipe) Context() context.Context { return s.ctx }
func (s *watchPipe) Recv() (*pb.WatchRequest, error) {
	select {
	case req := <-s.requests:
		return req, nil
	case <-s.ctx.Done():
		return nil, io.EOF
	}
}
func (s *watchPipe) Send(r *pb.WatchResponse) error {
	select {
	case s.replies <- r:
		return nil
	case <-s.ctx.Done():
		return s.ctx.Err()
	}
}
func (s *watchPipe) subscribe(key string, periodic bool) int64 {
	cr := &pb.WatchCreateRequest{Key: []byte(key), ProgressNotify: periodic}
	s.requests <- &pb.WatchRequest{RequestUnion: &pb.WatchRequest_CreateRequest{CreateRequest: cr}}
	for {
		if reply := <-s.replies; reply.Created {
			return reply.WatchId
		}
	}
}

func TestVK8SWatchTimers(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		b := new(idleBackend)
		s := &watchPipe{ctx: ctx, requests: make(chan *pb.WatchRequest), replies: make(chan *pb.WatchResponse, 32)}
		go New(b, "sqlite", 5*time.Second, "").Watch(s)
		s.subscribe("ordinary", false)
		time.Sleep(time.Minute)
		synctest.Wait()
		if n := b.revisions.Load(); n != 0 || len(s.replies) != 0 {
			t.Fatalf("ordinary watch polled for progress %d times", n)
		}

		// Separate explicit requests reach the upstream broadcast handler
		// without enabling periodic checks on this stream.
		for range 2 {
			s.requests <- &pb.WatchRequest{RequestUnion: &pb.WatchRequest_ProgressRequest{ProgressRequest: &pb.WatchProgressRequest{}}}
			time.Sleep(200 * time.Millisecond)
			synctest.Wait()
			select {
			case r := <-s.replies:
				if r.WatchId != -1 || r.Header.Revision != 42 {
					t.Fatalf("broadcast %v", r)
				}
			default:
				t.Fatal("missing broadcast progress")
			}
		}
		time.Sleep(time.Minute)
		synctest.Wait()
		if n := b.revisions.Load(); n != 2 {
			t.Fatalf("expected two requested checks, got %d", n)
		}

		// Two additional watches opt into periodic progress on the same
		// stream. One shared timer fires every 5 to 5.5 seconds.
		first := s.subscribe("one", true)
		second := s.subscribe("two", true)
		synctest.Wait()
		for len(s.replies) > 0 {
			<-s.replies
		}
		before := b.revisions.Load()
		time.Sleep(6 * time.Second)
		synctest.Wait()
		if n := b.revisions.Load() - before; n != 1 {
			t.Fatalf("expected one periodic check, got %d", n)
		}
		seen := map[int64]int{}
		for len(s.replies) > 0 {
			r := <-s.replies
			if r.Header.Revision != 42 {
				t.Fatalf("progress %v", r)
			}
			seen[r.WatchId]++
		}
		if len(seen) != 2 || seen[first] != 1 || seen[second] != 1 {
			t.Fatalf("periodic progress %v", seen)
		}
		cancel()
		synctest.Wait()
		before = b.revisions.Load()
		time.Sleep(time.Minute)
		if b.revisions.Load() != before {
			t.Fatal("progress continued after stream cancellation")
		}
	})
}
