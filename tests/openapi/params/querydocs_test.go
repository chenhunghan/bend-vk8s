package endpoints

import (
	"reflect"
	"testing"

	restful "github.com/emicklei/go-restful/v3"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

func TestQueryDocs(t *testing.T) {
	ws := new(restful.WebService)
	build := func(docs queryDocs, exclude ...string) []*restful.Parameter {
		r := ws.GET("/list").To(func(*restful.Request, *restful.Response) {})
		var err error
		if docs == nil {
			err = AddObjectParams(ws, r, &metav1.ListOptions{}, exclude...)
		} else {
			err = docs.add(ws, r, &metav1.ListOptions{}, exclude...)
		}
		if err != nil {
			t.Fatal(err)
		}
		return r.Build().ParameterDocs
	}
	docs := make(queryDocs)
	a, b := build(docs), build(docs)
	c, d := build(nil), build(nil)
	e := build(make(queryDocs))
	if len(a) == 0 || !reflect.DeepEqual(a, c) || !reflect.DeepEqual(a, b) || !reflect.DeepEqual(a, e) {
		t.Fatal("list documentation changed")
	}
	for i := range a {
		if a[i] != b[i] || a[i] == e[i] || c[i] == d[i] {
			t.Fatalf("wrong scope for %s", a[i].Data().Name)
		}
	}
	f := build(docs, "watch", "allowWatchBookmarks")
	if len(f) != len(a)-2 || !reflect.DeepEqual(f, build(nil, "watch", "allowWatchBookmarks")) {
		t.Fatal("wrong exclusions")
	}
	p := docs.query(ws, "string", "name", "description")
	if p != docs.query(ws, "string", "name", "description") || p == docs.query(ws, "string", "name", "other") || p == docs.query(ws, "boolean", "name", "description") || p == docs.query(ws, "string", "other", "description") {
		t.Fatal("incorrect parameter identity")
	}
}
