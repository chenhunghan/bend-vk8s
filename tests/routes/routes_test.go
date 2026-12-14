package restful

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"reflect"
	"regexp"
	"runtime"
	"sort"
	"strings"
	"sync"
	"testing"
)

func TestVK8SMatchers(t *testing.T) {
	if _, err := newPathExpression("/bad/{id:[}"); err == nil {
		t.Fatal("invalid regex accepted")
	}
	for _, path := range []string{"/pods/{name}", "/proxy/{path:*}", "/foo.bar/{id:[0-9]+}", "/"} {
		expr, err := newPathExpression(path)
		if err != nil {
			t.Fatal(err)
		}
		want := regexp.MustCompile(expr.Source)
		var wg sync.WaitGroup
		for i := 0; i < 16; i++ {
			wg.Go(func() {
				for _, s := range []string{"/pods/x", "/pods/y/log", "/proxy/sub/path", "/foo.bar/12", "/fooXbar/xx", "/", ""} {
					if expr.Matcher.MatchString(s) != want.MatchString(s) || !reflect.DeepEqual(expr.Matcher.FindStringSubmatch(s), want.FindStringSubmatch(s)) {
						t.Errorf("path %q input %q", path, s)
					}
				}
			})
		}
		wg.Wait()
	}
}

func TestVK8SRouting(t *testing.T) {
	c := NewContainer()
	ws := new(WebService).Path("/api/v1")
	const path = "/namespaces/{namespace}/pods/{name}"
	noop := func(*Request, *Response) {}
	ws.Route(ws.GET(path).To(noop))
	ws.Route(ws.DELETE(path).To(noop))
	c.Add(ws)
	req := httptest.NewRequest("GET", "/api/v1/namespaces/ns/pods/p", nil)
	for _, router := range []RouteSelector{CurlyRouter{}, RouterJSR311{}} {
		service, route, err := router.SelectRoute(c.RegisteredWebServices(), req)
		if err != nil || service != ws || route == nil || route.Method != "GET" {
			t.Fatalf("%T: %v %v", router, route, err)
		}
		if got := (RouterJSR311{}).ExtractParameters(route, service, req.URL.Path); got["namespace"] != "ns" || got["name"] != "p" {
			t.Fatal(got)
		}
	}
	req.Method = "OPTIONS"
	if got := c.computeAllowedMethods(NewRequest(req)); !reflect.DeepEqual(got, []string{"GET", "DELETE"}) {
		t.Fatal(got)
	}
}

// Build one relative expression per operation, excluding API group roots.
// Keep input strings and the pointer slice live across both collections.
func routePaths(t testing.TB) []string {
	spec := os.Getenv("VK8S_SWAGGER")
	if spec == "" {
		t.Skip("set VK8S_SWAGGER to the Kubernetes swagger.json")
	}
	data, err := os.ReadFile(spec)
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Paths map[string]map[string]json.RawMessage
	}
	if err = json.Unmarshal(data, &doc); err != nil {
		t.Fatal(err)
	}
	var paths []string
	for path, ops := range doc.Paths {
		tokens := strings.Split(strings.TrimPrefix(path, "/"), "/")
		skip := 2
		if tokens[0] == "apis" {
			skip = 3
		}
		if len(tokens) <= skip {
			continue
		}
		for method := range ops {
			switch method {
			case "get", "post", "delete", "put", "patch", "head", "options":
				paths = append(paths, "/"+strings.Join(tokens[skip:], "/"))
			}
		}
	}
	sort.Strings(paths)
	if len(paths) < 900 {
		t.Fatal(len(paths))
	}
	return paths
}

func BenchmarkVK8SRegistration(b *testing.B) {
	paths := routePaths(b)
	b.ReportAllocs()
	for b.Loop() {
		for _, path := range paths {
			if _, err := newPathExpression(path); err != nil {
				b.Fatal(err)
			}
		}
	}
}

func TestVK8SRouteHeap(t *testing.T) {
	paths := routePaths(t)
	var err error
	exprs := make([]*pathExpression, len(paths))
	measure := func() uint64 {
		runtime.GC()
		var m runtime.MemStats
		runtime.ReadMemStats(&m)
		return m.HeapAlloc
	}
	before := measure()
	for i, path := range paths {
		exprs[i], err = newPathExpression(path)
		if err != nil {
			t.Fatal(err)
		}
	}
	after := measure()
	runtime.KeepAlive(paths)
	runtime.KeepAlive(exprs)
	t.Logf("%d route expressions retained %d bytes", len(paths), int64(after)-int64(before))
}
