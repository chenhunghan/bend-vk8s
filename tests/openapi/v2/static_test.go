package handler

import (
	"bytes"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"runtime"
	"sync"
	"sync/atomic"
	"testing"
	"weak"

	"k8s.io/kube-openapi/pkg/validation/spec"
)

const pathV2 = "/openapi/v2"

func getV2(m *http.ServeMux, accept, tag string) *httptest.ResponseRecorder {
	req := httptest.NewRequest("GET", pathV2, nil)
	req.Header.Set("Accept", accept)
	if tag != "" {
		req.Header.Set("If-None-Match", tag)
	}
	w := httptest.NewRecorder()
	m.ServeHTTP(w, req)
	return w
}

func installV2(t *testing.T, compact bool) (*http.ServeMux, weak.Pointer[spec.Swagger]) {
	t.Helper()
	buf, err := os.ReadFile(os.Getenv("VK8S_SWAGGER"))
	if err != nil {
		t.Fatal(err)
	}
	s := new(spec.Swagger)
	if err = s.UnmarshalJSON(buf); err != nil {
		t.Fatal(err)
	}
	m := http.NewServeMux()
	if compact {
		RegisterStaticV2(func() (*spec.Swagger, error) { return s, nil }, pathV2, m)
	} else {
		NewOpenAPIService(s).RegisterOpenAPIVersionedService(pathV2, m)
	}
	return m, weak.Make(s)
}

func TestV2Wire(t *testing.T) {
	a, _ := installV2(t, false)
	b, _ := installV2(t, true)
	var wg sync.WaitGroup
	for _, accept := range []string{"application/" + subTypeProtobuf, "application/" + subTypeJSON, "application/" + subTypeProtobufDeprecated, "application/xml"} {
		for range 2 {
			wg.Go(func() {
				x, y := getV2(a, accept, ""), getV2(b, accept, "")
				tag := x.Header().Get("Etag")
				if x.Code != y.Code || tag != y.Header().Get("Etag") || x.Header().Get("Content-Type") != y.Header().Get("Content-Type") || !bytes.Equal(x.Body.Bytes(), y.Body.Bytes()) {
					t.Errorf("different response for %s", accept)
				}
				if accept != "application/xml" && (x.Code != 200 || tag == "" || getV2(b, accept, tag).Code != 304) {
					t.Errorf("failed negotiation for %s", accept)
				}
			})
		}
	}
	wg.Wait()
}

func TestV2BuildOnDemand(t *testing.T) {
	var calls atomic.Int32
	m := http.NewServeMux()
	RegisterStaticV2(func() (*spec.Swagger, error) {
		if calls.Add(1) == 1 {
			return nil, errors.New("temporary build failure")
		}
		return new(spec.Swagger), nil
	}, pathV2, m)
	if calls.Load() != 0 {
		t.Fatal("built during registration")
	}
	if got := getV2(m, "application/json", "").Code; got != http.StatusServiceUnavailable {
		t.Fatalf("failed build returned %d", got)
	}
	var wg sync.WaitGroup
	for range 12 {
		wg.Go(func() {
			if got := getV2(m, "application/json", "").Code; got != http.StatusOK {
				t.Errorf("retry returned %d", got)
			}
		})
	}
	wg.Wait()
	if n := calls.Load(); n != 2 {
		t.Fatalf("expected one failed build and one shared retry, got %d calls", n)
	}
}

func TestV2Retry(t *testing.T) {
	// A temporary serialization failure must leave the source available.
	s := new(spec.Swagger)
	s.Extensions = spec.Extensions{"x-invalid": make(chan int)}
	m := http.NewServeMux()
	RegisterStaticV2(func() (*spec.Swagger, error) { return s, nil }, pathV2, m)
	if got := getV2(m, "application/json", "").Code; got != http.StatusServiceUnavailable {
		t.Fatalf("bad schema returned %d", got)
	}
	delete(s.Extensions, "x-invalid")
	s.Swagger = "2.0"
	w := getV2(m, "application/json", "")
	if w.Code != http.StatusOK || !bytes.Contains(w.Body.Bytes(), []byte(`"swagger":"2.0"`)) {
		t.Fatalf("retry returned %d %q", w.Code, w.Body)
	}
}

func TestV2Heap(t *testing.T) {
	for _, compact := range []bool{false, true} {
		var before, after runtime.MemStats
		runtime.GC()
		runtime.GC()
		runtime.ReadMemStats(&before)
		m, tree := installV2(t, compact)
		if getV2(m, "application/json", "").Code != 200 {
			t.Fatal("failed to serve")
		}
		runtime.GC()
		runtime.GC()
		runtime.ReadMemStats(&after)
		if (tree.Value() == nil) != compact {
			t.Errorf("unexpected tree lifetime for compact=%t", compact)
		}
		runtime.KeepAlive(m)
		t.Logf("compact=%t retained=%d KiB", compact, (int64(after.HeapAlloc)-int64(before.HeapAlloc))/1024)
	}
}
