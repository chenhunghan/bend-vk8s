// Tests for the generated adapter in Kubernetes storagebackend/factory.
package factory

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	clientv3 "go.etcd.io/etcd/client/v3"
	"go.etcd.io/etcd/client/v3/kubernetes"
	utilnet "k8s.io/apimachinery/pkg/util/net"
	"k8s.io/apiserver/pkg/server/egressselector"
	"k8s.io/apiserver/pkg/storage"
	"k8s.io/apiserver/pkg/storage/etcd3/testserver"
	etcdfeature "k8s.io/apiserver/pkg/storage/feature"
	"k8s.io/apiserver/pkg/storage/storagebackend"
	"k8s.io/component-base/tracing"
)

func localTransport() storagebackend.TransportConfig {
	return storagebackend.TransportConfig{ServerList: []string{"unix:///var/lib/vcluster/kine.sock"}, TracerProvider: tracing.NewNoopTracerProvider()}
}

func TestVK8SLocalOnly(t *testing.T) {
	if !vk8sLocal(localTransport()) {
		t.Fatal("default transport excluded")
	}
	for _, change := range []func(*storagebackend.TransportConfig){
		func(c *storagebackend.TransportConfig) { c.ServerList = nil },
		func(c *storagebackend.TransportConfig) { c.ServerList = append(c.ServerList, "http://localhost:2379") },
		func(c *storagebackend.TransportConfig) { c.ServerList = []string{"unix:///other.sock"} },
		func(c *storagebackend.TransportConfig) { c.ServerList = []string{"https://127.0.0.1:2379"} },
		func(c *storagebackend.TransportConfig) { c.KeyFile = "key" },
		func(c *storagebackend.TransportConfig) { c.CertFile = "cert" },
		func(c *storagebackend.TransportConfig) { c.TrustedCAFile = "ca" },
		func(c *storagebackend.TransportConfig) { c.TracerProvider = nil },
		func(c *storagebackend.TransportConfig) {
			c.EgressLookup = func(egressselector.NetworkContext) (utilnet.DialFunc, error) { return nil, nil }
		},
	} {
		c := localTransport()
		change(&c)
		if vk8sLocal(c) {
			t.Fatalf("shared custom transport %+v", c)
		}
	}
}

// Only redirect the dial. Exercise the real etcd KV, lease, and watch RPCs.
func redirect(t *testing.T) *atomic.Int32 {
	t.Helper()
	endpoints := testserver.RunEtcd(t, nil).Endpoints()
	dial := newETCD3Client
	var calls atomic.Int32
	newETCD3Client = func(c storagebackend.TransportConfig) (*kubernetes.Client, error) {
		calls.Add(1)
		c.ServerList = endpoints
		return dial(c)
	}
	t.Cleanup(func() { newETCD3Client = dial })
	return &calls
}

func TestVK8SResourceLifetime(t *testing.T) {
	calls := redirect(t)
	c := localTransport()
	a, base, releaseA, err := vk8sStorageClient(c)
	if err != nil {
		t.Fatal(err)
	}
	defer releaseA()
	b, other, releaseB, err := vk8sStorageClient(c)
	if err != nil {
		t.Fatal(err)
	}
	defer releaseB()
	if base != other || a.Client == b.Client || a.Watcher == b.Watcher || a.Lease == b.Lease || calls.Load() != 1 {
		t.Fatal("unexpected resource sharing")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	wa := a.Watch(ctx, "/a", clientv3.WithCreatedNotify())
	wb := b.Watch(ctx, "/b", clientv3.WithCreatedNotify())
	for _, ch := range []clientv3.WatchChan{wa, wb} {
		if r := <-ch; !r.Created {
			t.Fatalf("watch creation: %+v", r)
		}
	}
	releaseA()
	releaseA()
	if a.Ctx().Err() == nil || base.Ctx().Err() != nil {
		t.Fatal("first release cancelled wrong client")
	}
	if _, ok := <-wa; ok {
		t.Fatal("watch outlived its resource")
	}
	lease, err := b.Lease.Grant(ctx, 60)
	if err != nil {
		t.Fatal(err)
	}
	put, err := b.Kubernetes.OptimisticPut(ctx, "/b", []byte("alive"), 0, kubernetes.PutOptions{LeaseID: lease.ID})
	if err != nil || !put.Succeeded {
		t.Fatalf("write: %+v %v", put, err)
	}
	if r := <-wb; len(r.Events) != 1 || string(r.Events[0].Kv.Value) != "alive" {
		t.Fatalf("watch: %+v", r)
	}
	if got, err := b.Kubernetes.Get(ctx, "/b", kubernetes.GetOptions{}); err != nil || got.KV == nil || string(got.KV.Value) != "alive" {
		t.Fatalf("read: %+v %v", got, err)
	}
	releaseB()
	if base.Ctx().Err() == nil {
		t.Fatal("last release left transport open")
	}
}

func TestVK8SFactoryCleanup(t *testing.T) {
	calls := redirect(t)
	c := storagebackend.ConfigForResource{}
	c.Transport = localTransport()
	if _, _, err := newETCD3Storage(c, nil, nil, ""); err == nil {
		t.Fatal("invalid resource prefix accepted")
	}
	if vk8sConn.client != nil || vk8sConn.users != 0 {
		t.Fatal("failed store leaked client")
	}
	_, destroy, err := newETCD3Storage(c, nil, nil, "/pods")
	if err != nil {
		t.Fatal(err)
	}
	defer destroy()
	deadline := time.Now().Add(5 * time.Second)
	for !etcdfeature.DefaultFeatureSupportChecker.Supports(storage.RequestWatchProgress) {
		if time.Now().After(deadline) {
			t.Fatal("endpoint did not pass watch progress check")
		}
		time.Sleep(10 * time.Millisecond)
	}
	var wg sync.WaitGroup
	for range 32 {
		wg.Go(func() {
			_, closeStore, err := newETCD3Storage(c, nil, nil, "/events")
			if err != nil {
				t.Error(err)
				return
			}
			closeStore()
			closeStore()
		})
	}
	wg.Wait()
	destroy()
	if calls.Load() != 2 || vk8sConn.client != nil || vk8sConn.users != 0 {
		t.Fatal("unexpected connection lifetime")
	}
}

func TestVK8SDialFailure(t *testing.T) {
	dial := newETCD3Client
	defer func() { newETCD3Client = dial }()
	failure := errors.New("dial failed")
	newETCD3Client = func(storagebackend.TransportConfig) (*kubernetes.Client, error) { return nil, failure }
	_, _, _, err := vk8sStorageClient(localTransport())
	if !errors.Is(err, failure) || vk8sConn.users != 0 || vk8sConn.client != nil {
		t.Fatal("failed dial retained")
	}
}

func TestVK8SEtcdLogger(t *testing.T) {
	var wg sync.WaitGroup
	start := make(chan struct{})
	for range 16 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			logger := etcd3ClientLogger()
			if logger == nil || logger != etcd3ClientLogger() || logger.Name() != "etcd-client" {
				t.Error("expected one named logger for all storage clients")
			}
		}()
	}
	close(start)
	wg.Wait()
}
