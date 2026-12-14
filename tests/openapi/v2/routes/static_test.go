package routes

import (
	"bytes"
	"net/http/httptest"
	"testing"

	restful "github.com/emicklei/go-restful/v3"
	"k8s.io/apiserver/pkg/server/mux"
	"k8s.io/kube-openapi/pkg/common"
	"k8s.io/kube-openapi/pkg/validation/spec"
)

func TestV2Delegate(t *testing.T) {
	for _, root := range []string{"/api/v1", "/apis/apiextensions.k8s.io/v1", "/apis/apiregistration.k8s.io/v1"} {
		t.Run(root, func(t *testing.T) {
			c := restful.NewContainer()
			c.Add(new(restful.WebService).Path(root))
			m := mux.NewPathRecorderMux("test")
			builds := 0
			oa := OpenAPI{Config: &common.Config{Info: &spec.Info{}, GetDefinitions: func(common.ReferenceCallback) map[string]common.OpenAPIDefinition {
				builds++
				return nil
			}}}
			service, tree := oa.InstallV2(c, m)
			if (builds == 0) != (root == "/api/v1") {
				t.Fatalf("unexpected definition builds during registration: %d", builds)
			}
			read := func() []byte {
				w := httptest.NewRecorder()
				m.ServeHTTP(w, httptest.NewRequest("GET", "/openapi/v2", nil))
				if w.Code != 200 {
					t.Fatalf("status %d", w.Code)
				}
				return w.Body.Bytes()
			}
			first := read()
			if root == "/api/v1" {
				if tree != nil || service != nil || !bytes.Equal(first, read()) || builds != 1 {
					t.Fatal("expected an immutable core API")
				}
				return
			}
			if tree == nil || service == nil {
				t.Fatal("missing dynamic V2 controller inputs")
			}
			next := *tree
			next.Info = &spec.Info{InfoProps: spec.InfoProps{Title: "updated"}}
			if err := service.UpdateSpec(&next); err != nil {
				t.Fatal(err)
			}
			if !bytes.Contains(read(), []byte("updated")) {
				t.Fatal("lost dynamic V2 update")
			}
		})
	}
}
