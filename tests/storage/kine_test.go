package factory

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"runtime"
	"sync/atomic"
	"testing"
	"time"

	clientv3 "go.etcd.io/etcd/client/v3"
	"go.etcd.io/etcd/client/v3/kubernetes"
	"k8s.io/apiserver/pkg/storage/storagebackend"
)

// Use the guest builder's SQLite-only Kine on a private Unix socket.
// Keep the socket name short even on macOS with a long TMPDIR.
func TestVK8SKine(t *testing.T) {
	binary := os.Getenv("VK8S_TEST_KINE")
	if binary == "" {
		t.Skip("run tests/storage.sh with the Kine source archive")
	}
	dir, err := os.MkdirTemp("/tmp", "vk8s-store-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	socket := dir + "/kine.sock"
	addr := "unix://" + socket
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	var cmd *exec.Cmd
	stop := func() {
		if cmd != nil && cmd.Process != nil && cmd.ProcessState == nil {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
		}
	}
	defer stop()
	start := func(t *testing.T) {
		t.Helper()
		stop()
		if err := os.Remove(socket); err != nil && !os.IsNotExist(err) {
			t.Fatal(err)
		}
		cmd = exec.CommandContext(ctx, binary, "--listen-address="+addr, "--metrics-bind-address=0",
			"--endpoint=sqlite://"+dir+"/state.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate")
		cmd.Dir = dir
		cmd.Env = []string{"HOME=" + dir, "TMPDIR=" + dir}
		cmd.Stderr = os.Stderr
		if err := cmd.Start(); err != nil {
			t.Fatal(err)
		}
		for {
			if _, err := os.Stat(socket); err == nil {
				break
			}
			if ctx.Err() != nil {
				t.Fatal(ctx.Err())
			}
			time.Sleep(10 * time.Millisecond)
		}
	}
	start(t)

	dial := newETCD3Client
	defer func() { newETCD3Client = dial }()
	var calls atomic.Int32
	newETCD3Client = func(c storagebackend.TransportConfig) (*kubernetes.Client, error) {
		calls.Add(1)
		c.ServerList = []string{addr}
		return dial(c)
	}
	for _, mode := range []string{"separate", "shared"} {
		t.Run(mode, func(t *testing.T) {
			calls.Store(0)
			const n = 96
			config := localTransport()
			want := int32(1)
			if mode == "separate" {
				config.ServerList = []string{addr}
				want = n
			}
			var start, end runtime.MemStats
			runtime.GC()
			runtime.ReadMemStats(&start)
			before := runtime.NumGoroutine()
			var clients []*kubernetes.Client
			for i := range n {
				c, _, closeClient, err := vk8sStorageClient(config)
				if err != nil {
					t.Fatal(err)
				}
				defer closeClient()
				clients = append(clients, c)
				if _, err := c.Kubernetes.Get(ctx, fmt.Sprintf("/registry/%s/%d", mode, i), kubernetes.GetOptions{}); err != nil {
					t.Fatal(err)
				}
			}
			runtime.GC()
			runtime.ReadMemStats(&end)
			t.Logf("clients=%d dials=%d additional goroutines=%d heap delta=%d", n, calls.Load(), runtime.NumGoroutine()-before, int64(end.HeapAlloc)-int64(start.HeapAlloc))
			if calls.Load() != want {
				t.Fatalf("expected %d transports", want)
			}

			// Watch the same key on independent streams, then close one view.
			key := "/registry/" + mode + "/probe"
			a := clients[0].Watch(ctx, key, clientv3.WithCreatedNotify())
			b := clients[1].Watch(ctx, key, clientv3.WithCreatedNotify())
			if !(<-a).Created || !(<-b).Created {
				t.Fatal("watch creation failed")
			}
			if err := clients[0].Watcher.Close(); err != nil {
				t.Fatal(err)
			}
			if _, open := <-a; open {
				t.Fatal("watch still open")
			}
			if _, err := clients[n-1].KV.Put(ctx, key, "alive"); err != nil {
				t.Fatal(err)
			}
			if r := <-b; len(r.Events) != 1 || string(r.Events[0].Kv.Value) != "alive" {
				t.Fatalf("watch response: %+v", r)
			}
		})
	}

	t.Run("restart", func(t *testing.T) {
		calls.Store(0)
		const n = 4
		var clients [n]*kubernetes.Client
		var watches [n]clientv3.WatchChan
		const key = "/registry/restart/probe"
		for i := range n {
			c, _, release, err := vk8sStorageClient(localTransport())
			if err != nil {
				t.Fatal(err)
			}
			defer release()
			clients[i] = c
			watches[i] = c.Watch(ctx, key, clientv3.WithCreatedNotify())
			if r := <-watches[i]; !r.Created {
				t.Fatalf("watch %d: %+v", i, r)
			}
		}
		write := func(value string) int64 {
			t.Helper()
			resp, err := clients[0].KV.Put(ctx, key, value)
			if err != nil {
				t.Fatal(err)
			}
			return resp.Header.Revision
		}
		receive := func(rev int64, value string) {
			t.Helper()
			for i, ch := range watches {
				select {
				case r, ok := <-ch:
					if !ok || len(r.Events) != 1 || r.Events[0].Kv.ModRevision != rev || string(r.Events[0].Kv.Value) != value {
						t.Fatalf("watch %d expected %s at %d, got %+v", i, value, rev, r)
					}
				case <-ctx.Done():
					t.Fatal(ctx.Err())
				}
			}
		}
		first := write("before")
		receive(first, "before")
		start(t)
		got, err := clients[1].Kubernetes.Get(ctx, key, kubernetes.GetOptions{})
		if err != nil || got.KV == nil || got.KV.ModRevision != first || string(got.KV.Value) != "before" {
			t.Fatalf("reopened store: %+v %v", got, err)
		}
		next := write("after")
		if next <= first {
			t.Fatal("revision did not advance")
		}
		receive(next, "after")
		if calls.Load() != 1 {
			t.Fatal("transport was replaced")
		}
	})
}
