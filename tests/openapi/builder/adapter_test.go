package builder_test

import (
	"runtime"
	"testing"
	"weak"

	"github.com/emicklei/go-restful/v3"
	"k8s.io/kube-openapi/pkg/builder"
	"k8s.io/kube-openapi/pkg/builder3"
	"k8s.io/kube-openapi/pkg/common"
	"k8s.io/kube-openapi/pkg/common/restfuladapter"
)

// Both builders install a route callback in a long-lived config. An
// unused definition must be collectible while the callback still works.
func TestRouteAdapterLifetime(t *testing.T) {
	for _, version := range []string{"v2", "v3"} {
		t.Run(version, func(t *testing.T) {
			var unused weak.Pointer[[4096]byte]
			defs := func(common.ReferenceCallback) map[string]common.OpenAPIDefinition {
				payload := new([4096]byte)
				unused = weak.Make(payload)
				var d common.OpenAPIDefinition
				d.Schema.Default = payload
				return map[string]common.OpenAPIDefinition{"unused": d}
			}
			initial := func(*restful.Route) (string, []string, error) { return "initial", nil, nil }
			current := func(r *restful.Route) (string, []string, error) { return r.Operation, []string{"tag"}, nil }
			var adapter func(common.Route) (string, []string, error)
			var err error
			if version == "v2" {
				c := &common.Config{GetDefinitions: defs, GetOperationIDAndTags: initial}
				_, err = builder.BuildOpenAPISpecFromRoutes(nil, c)
				adapter = c.GetOperationIDAndTagsFromRoute
				c.GetOperationIDAndTags = current
			} else {
				c := &common.OpenAPIV3Config{GetDefinitions: defs, GetOperationIDAndTags: initial}
				_, err = builder3.BuildOpenAPISpecFromRoutes(nil, c)
				adapter = c.GetOperationIDAndTagsFromRoute
				c.GetOperationIDAndTags = current
			}
			if err != nil || adapter == nil || unused == (weak.Pointer[[4096]byte]{}) {
				t.Fatalf("builder setup failed: %v", err)
			}
			runtime.GC()
			runtime.GC()
			if unused.Value() != nil {
				t.Error("route adapter retained unused definitions")
			}
			id, tags, err := adapter(&restfuladapter.RouteAdapter{Route: &restful.Route{Operation: "readPod"}})
			if err != nil || id != "readPod" || len(tags) != 1 || tags[0] != "tag" {
				t.Fatalf("operation = %q, %v, %v", id, tags, err)
			}
			if _, _, err = adapter(nil); err == nil {
				t.Error("accepted a non-restful route")
			}
		})
	}
}
