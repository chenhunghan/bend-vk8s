package restful

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestVK8STokenRouting(t *testing.T) {
	ws := new(WebService).Path("/api/v1")
	ws.Route(ws.GET("/pods/{name}").To(func(*Request, *Response) {}))
	req := httptest.NewRequest("GET", "/api/v1/pods/test", nil)
	_, route, err := (CurlyRouter{}).SelectRoute([]*WebService{ws}, req)
	if err != nil || route == nil {
		t.Fatal(err)
	}
	if ws.pathExpr.Matcher.re != nil || route.pathExpr.Matcher.re != nil {
		t.Fatal("token matching retained a regexp")
	}
	m := &route.pathExpr.Matcher
	if !m.MatchString("/pods/test") || m.re == nil {
		t.Fatal("regexp unavailable")
	}
	first := m.re
	if m.FindStringSubmatch("/pods/other") == nil || m.re != first {
		t.Fatal("regexp was not reused")
	}
}

func TestVK8SRouteValidation(t *testing.T) {
	for _, path := range []string{"/{id:[0-9]+}", "/proxy/{path:*}", "/" + strings.Repeat("x", 512)} {
		e, err := newPathExpression(path)
		if err != nil || e.Matcher.re == nil {
			t.Fatalf("expected validated expression for %q: %v", path, err)
		}
		first := e.Matcher.re
		e.Matcher.MatchString("/12")
		if first != e.Matcher.re {
			t.Fatal("recompiled validated expression")
		}
	}
	if _, err := newPathExpression("/bad/\xff"); err == nil {
		t.Fatal("invalid UTF-8 accepted")
	}
}
