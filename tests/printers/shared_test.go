package internalversion_test

import (
	"reflect"
	"runtime"
	"sync"
	"testing"

	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	api "k8s.io/kubernetes/pkg/apis/core"
	"k8s.io/kubernetes/pkg/printers"
	internal "k8s.io/kubernetes/pkg/printers/internalversion"
)

// A custom handler must still receive every original registration.
type forwarding struct{ printers.PrintHandler }

func private(g printers.PrintHandler) { internal.AddHandlers(forwarding{g}) }

func TestVK8SPrinterIsolation(t *testing.T) {
	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			g := printers.NewTableGenerator().With(internal.AddHandlers)
			ref := printers.NewTableGenerator().With(private)
			pod := &api.Pod{ObjectMeta: metav1.ObjectMeta{Name: "one", ResourceVersion: "17"}}
			for _, opts := range []printers.GenerateOptions{{}, {Wide: true}, {Wide: true, NoHeaders: true}, {Wide: true}} {
				got, err := g.GenerateTable(pod, opts)
				want, refErr := ref.GenerateTable(pod, opts)
				if err != nil || refErr != nil || !reflect.DeepEqual(got, want) {
					t.Errorf("different Pod table for %+v, errors %v %v", opts, err, refErr)
					return
				}
				if len(got.ColumnDefinitions) > 0 {
					got.ColumnDefinitions[0].Name = "changed"
				}
			}
		}()
	}
	wg.Wait()
}

func TestVK8SPrinterExtension(t *testing.T) {
	type extension struct{ metav1.Status }
	a := printers.NewTableGenerator().With(internal.AddHandlers)
	b := printers.NewTableGenerator().With(internal.AddHandlers)
	custom := func(*extension, printers.GenerateOptions) ([]metav1.TableRow, error) {
		return []metav1.TableRow{{Cells: []interface{}{"extra"}}}, nil
	}
	if err := a.TableHandler(nil, custom); err != nil {
		t.Fatal(err)
	}
	if _, err := b.GenerateTable(&extension{}, printers.GenerateOptions{}); err == nil {
		t.Fatal("custom handler leaked")
	}
	c := printers.NewTableGenerator()
	if err := c.TableHandler(nil, custom); err != nil {
		t.Fatal(err)
	}
	internal.AddHandlers(c)
	for _, g := range []*printers.HumanReadableGenerator{a, c} {
		table, err := g.GenerateTable(&extension{}, printers.GenerateOptions{})
		if err != nil || table.Rows[0].Cells[0] != "extra" {
			t.Fatal("lost custom registration")
		}
		duplicate := func(*api.Pod, printers.GenerateOptions) ([]metav1.TableRow, error) { return nil, nil }
		if g.TableHandler(nil, duplicate) == nil {
			t.Fatal("accepted duplicate Pod registration")
		}
		if _, err := g.GenerateTable(&api.PodList{}, printers.GenerateOptions{}); err != nil {
			t.Fatal(err)
		}
	}
}

func BenchmarkVK8SPrinterRegistration(b *testing.B) {
	for _, tc := range []struct {
		name     string
		register func(printers.PrintHandler)
	}{{"private", private}, {"default", internal.AddHandlers}} {
		b.Run(tc.name, func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				var generators [63]*printers.HumanReadableGenerator
				for j := range generators {
					generators[j] = printers.NewTableGenerator().With(tc.register)
				}
				runtime.KeepAlive(generators)
			}
		})
	}
}

func TestVK8SPrinterRegistrationCount(t *testing.T) {
	calls := 0
	register := printers.StaticHandlers(func(h printers.PrintHandler) {
		calls++
		private(h)
	})
	for i := 0; i < 63; i++ {
		g := printers.NewTableGenerator().With(register)
		if _, err := g.GenerateTable(&api.PodList{}, printers.GenerateOptions{}); err != nil {
			t.Fatal(err)
		}
	}
	if calls != 1 {
		t.Fatalf("registered built-in handlers %d times", calls)
	}
}
