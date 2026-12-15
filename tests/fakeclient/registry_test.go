// Both constructors must see a complete scheme even on concurrent first use.
package fake

import (
	"context"
	"fmt"
	"sync"
	"testing"

	v1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

func TestVK8SConcurrentFakeClients(t *testing.T) {
	start := make(chan struct{})
	var wg sync.WaitGroup
	for i := range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			name := fmt.Sprintf("test-%d", i)
			pod := &v1.Pod{ObjectMeta: metav1.ObjectMeta{Name: name, Namespace: "default"}}
			<-start
			var c *Clientset
			if i%2 == 0 {
				c = NewSimpleClientset(pod)
			} else {
				c = NewClientset(pod)
			}
			pods, err := c.CoreV1().Pods("default").List(context.Background(), metav1.ListOptions{})
			if err != nil || len(pods.Items) != 1 || pods.Items[0].Name != name {
				t.Errorf("fake client %d returned %v, %v", i, pods, err)
			}
		}()
	}
	close(start)
	wg.Wait()
}
