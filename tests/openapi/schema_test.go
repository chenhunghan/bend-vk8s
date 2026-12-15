package handler3

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"k8s.io/kube-openapi/pkg/spec3"
)

func schemaFixture(t *testing.T, path string) *spec3.OpenAPI {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	spec := new(spec3.OpenAPI)
	if err = json.Unmarshal(data, spec); err != nil {
		t.Fatal(err)
	}
	return spec
}

func TestVK8SStaticHeap(t *testing.T) {
	mode := os.Getenv("VK8S_SCHEMA_MODE")
	if mode == "" {
		t.Skip("set VK8S_SCHEMA_MODE=original or packed for heap measurements")
	}
	files, err := filepath.Glob(filepath.Join(os.Getenv("VK8S_V3"), "*_openapi.json"))
	if err != nil || len(files) == 0 {
		t.Fatal("missing OpenAPI fixtures", err)
	}
	var before, after runtime.MemStats
	runtime.GC()
	runtime.ReadMemStats(&before)
	// Discovery-only measurements keep shared components alive for
	// comparison with older runs. Full reads isolate the handler.
	read := os.Getenv("VK8S_SCHEMA_READ")
	var components []*spec3.Components
	svc := NewOpenAPIService()
	for _, file := range files {
		spec := schemaFixture(t, file)
		if read == "" {
			components = append(components, spec.Components)
		}
		if mode == "packed" {
			svc.InstallStaticGroup(file, spec)
		} else if mode == "original" {
			svc.UpdateGroupVersion(file, spec)
		} else {
			t.Fatal(mode)
		}
	}
	start := time.Now()
	if _, _, err := svc.discoveryCache.Get(); err != nil {
		t.Fatal(err)
	}
	elapsed := time.Since(start)
	if typ := read; typ != "" {
		if typ == "protobuf" {
			typ = subTypeProtobuf
		} else if typ != subTypeJSON {
			t.Fatal("expected json or protobuf")
		}
		runtime.GC()
		runtime.GC()
		start = time.Now()
		for _, file := range files {
			if _, _, _, err := svc.getSingleGroupBytes(typ, file); err != nil {
				t.Fatal(err)
			}
		}
		t.Logf("%s first full read=%v", typ, time.Since(start))
	}
	runtime.GC()
	runtime.GC()
	if read != "" {
		runtime.GC()
	}
	runtime.ReadMemStats(&after)
	runtime.KeepAlive(components)
	runtime.KeepAlive(svc)
	t.Logf("%s groups=%d retained=%d allocated=%d discovery=%v", mode, len(files), after.HeapAlloc-before.HeapAlloc, after.TotalAlloc-before.TotalAlloc, elapsed)
}

func TestVK8SStaticGroup(t *testing.T) {
	const group = "apis/apps/v1"
	spec := schemaFixture(t, filepath.Join(os.Getenv("VK8S_V3"), "apis__apps__v1_openapi.json"))
	orig, compact := NewOpenAPIService(), NewOpenAPIService()
	orig.UpdateGroupVersion(group, spec)
	compact.InstallStaticGroup(group, spec)
	a, tag, err := orig.discoveryCache.Get()
	if err != nil {
		t.Fatal(err)
	}
	b, other, err := compact.discoveryCache.Get()
	if err != nil || tag != other || string(a.spec) != string(b.spec) {
		t.Fatal("discovery", err)
	}
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for _, typ := range []string{subTypeJSON, subTypeProtobuf, subTypeProtobufDeprecated} {
				want, hash, _, err := orig.getSingleGroupBytes(typ, group)
				if err != nil {
					t.Error(err)
					return
				}
				got, h, mod, err := compact.getSingleGroupBytes(typ, group)
				if err != nil || mod.IsZero() || h != hash || string(got) != string(want) {
					t.Errorf("different %s: %v", typ, err)
				}
			}
		}()
	}
	wg.Wait()
	compact.UpdateGroupVersion(group, &spec3.OpenAPI{})
	data, _, _, err := compact.getSingleGroupBytes(subTypeJSON, group)
	if err != nil || len(data) > 1024 {
		t.Fatal("replacement", err)
	}
	compact.DeleteGroupVersion(group)
	result, _, err := compact.discoveryCache.Get()
	if err != nil || strings.Contains(string(result.spec), group) {
		t.Fatal("stale discovery", err)
	}
}

func TestVK8SDiscoveryOnly(t *testing.T) {
	files, err := filepath.Glob(filepath.Join(os.Getenv("VK8S_V3"), "*_openapi.json"))
	if err != nil || len(files) == 0 {
		t.Fatal("missing OpenAPI fixtures", err)
	}
	packed := 0
	for _, file := range files {
		spec := schemaFixture(t, file)
		want, err := json.Marshal(spec)
		if err != nil {
			t.Fatal(err)
		}
		s := &staticSchema{source: spec}
		meta, etag, err := s.get(false)
		if err != nil || s.source != nil || meta.spec != nil || etag != computeETag(want) {
			t.Fatalf("discovery %s: %v", file, err)
		}
		if s.json.packed != nil {
			packed++
			if s.json.raw != nil || len(s.json.packed) >= len(want) {
				t.Fatalf("kept two representations of %s", file)
			}
		}
		wasPacked := s.json.packed != nil
		for i := 0; i < 2; i++ {
			got, hash, err := s.get(true)
			if wasPacked && (s.json.raw != nil || s.json.packed == nil) {
				t.Fatalf("expanded bytes pinned for %s", file)
			}
			if err != nil || hash != etag || !bytes.Equal(got.spec, want) {
				t.Fatalf("wire data %s: %v", file, err)
			}
		}
	}
	if packed == 0 {
		t.Fatal("no packed groups")
	}
}

func TestVK8SDirectRead(t *testing.T) {
	spec := schemaFixture(t, filepath.Join(os.Getenv("VK8S_V3"), "api__v1_openapi.json"))
	s := &staticSchema{source: spec}
	got, hash, err := s.get(true)
	if err != nil || s.source != nil || s.json.raw != nil || s.json.packed == nil || hash != computeETag(got.spec) {
		t.Fatal("direct read", err)
	}
	_, other, err := s.get(false)
	if err != nil || other != hash {
		t.Fatal("late discovery", err)
	}
}

func TestVK8SStaticReopen(t *testing.T) {
	doc := schemaFixture(t, filepath.Join(os.Getenv("VK8S_V3"), "api__v1_openapi.json"))
	want, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	s := &staticSchema{source: doc}
	first, tag, err := s.protobuf()
	if err != nil || tag != computeETag(want) || first.lastModified.IsZero() || s.source != nil {
		t.Fatal("protobuf first", err)
	}
	proto := bytes.Clone(first.spec)
	for _, wire := range []*staticWire{&s.json, &s.proto} {
		if wire.raw != nil || len(wire.packed) == 0 || len(wire.packed) >= wire.size {
			t.Fatal("expected a packed document")
		}
		// Force the cold path even when Go keeps a pooled value alive.
		wire.hot.Get()
	}
	runtime.GC()
	runtime.GC()
	for _, typ := range []string{subTypeProtobuf, subTypeJSON} {
		got, hash, err := s.get(false)
		if err != nil || got.spec != nil || hash != tag {
			t.Fatal("discovery changed after eviction", err)
		}
		expected := want
		if typ == subTypeProtobuf {
			got, hash, err = s.protobuf()
			expected = proto
		} else {
			got, hash, err = s.get(true)
		}
		if err != nil || hash != tag || got.lastModified != first.lastModified || !bytes.Equal(got.spec, expected) {
			t.Fatalf("reopened %s changed: %v", typ, err)
		}
	}
}
