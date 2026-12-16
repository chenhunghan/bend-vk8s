package mux

import (
	"context"
	"net/http"
	"strings"
	"testing"

	utilruntime "k8s.io/apimachinery/pkg/util/runtime"
)

// Exercise a registration deeper than the initial PC buffer.
func registerNested(m *PathRecorderMux, depth int) {
	if depth == 0 {
		m.Handle("/test", http.NotFoundHandler())
		return
	}
	registerNested(m, depth-1)
}

func registerOriginal(m *PathRecorderMux)    { registerNested(m, 80) }
func registerReplacement(m *PathRecorderMux) { m.UnlistedHandle("/test", http.NotFoundHandler()) }

func TestVK8SRegistrationTrace(t *testing.T) {
	old := utilruntime.ErrorHandlers
	defer func() { utilruntime.ErrorHandlers = old }()
	var messages []string
	utilruntime.ErrorHandlers = []utilruntime.ErrorHandler{func(_ context.Context, err error, _ string, _ ...interface{}) {
		messages = append(messages, err.Error())
	}}
	m := NewPathRecorderMux("test")
	registerOriginal(m)
	registerReplacement(m)
	if len(messages) != 1 {
		t.Fatalf("expected one duplicate, got %v", messages)
	}
	original, replacement, ok := strings.Cut(messages[0], "new registration from")
	if !ok || !strings.Contains(original, `duplicate path registration of "/test"`) ||
		!strings.Contains(original, ".registerOriginal") || !strings.Contains(replacement, ".registerReplacement") ||
		!strings.Contains(original, "registration_test.go:") || !strings.Contains(replacement, "registration_test.go:") {
		t.Fatal(messages[0])
	}
	m.Unregister("/test")
	registerReplacement(m)
	if len(messages) != 1 {
		t.Fatal("unregistered path kept a stale trace")
	}
}

func BenchmarkVK8SRegistrationTrace(b *testing.B) {
	m := NewPathRecorderMux("test")
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		m.trackCallers("/test")
		delete(m.pathStacks, "/test")
	}
}
