package pleg

import (
	"fmt"
	"reflect"
	"testing"

	"k8s.io/klog/v2"
	kc "k8s.io/kubernetes/pkg/kubelet/container"
)

func lifecyclePod(n int) *kc.Pod {
	p := &kc.Pod{ID: "pod", Sandboxes: []*kc.Container{createTestContainer("sandbox", kc.ContainerStateRunning)}}
	for i := 0; i < n; i++ {
		p.Containers = append(p.Containers, createTestContainer(fmt.Sprint(i), kc.ContainerStateRunning))
	}
	return p
}

func lifecycleEvents(a, b *kc.Pod, fast bool) []*PodLifecycleEvent {
	var list []*kc.Container
	if fast {
		list = lifecycleCandidates(a, b)
	} else {
		list = getContainersFromPods(a, b)
	}
	var events []*PodLifecycleEvent
	for _, c := range list {
		events = append(events, computeEvents(klog.Logger{}, a, b, &c.ID)...)
	}
	return events
}

func TestVK8SLifecycle(t *testing.T) {
	pods := []*kc.Pod{nil, {}, lifecyclePod(0), lifecyclePod(1), lifecyclePod(1), lifecyclePod(2)}
	for _, state := range []kc.State{kc.ContainerStateRunning, kc.ContainerStateExited, kc.ContainerStateUnknown, kc.ContainerStateCreated} {
		a, b := lifecyclePod(2), lifecyclePod(2)
		a.Containers[1].State = state
		b.Sandboxes[0].State = state
		pods = append(pods, a, b)
	}
	reordered, other, duplicate, replaced := lifecyclePod(2), lifecyclePod(1), lifecyclePod(2), lifecyclePod(1)
	reordered.Containers[0], reordered.Containers[1] = reordered.Containers[1], reordered.Containers[0]
	other.Containers[0].ID.Type = "other"
	duplicate.Containers[1].ID = duplicate.Containers[0].ID
	replaced.Sandboxes[0].ID.ID = "second"
	pods = append(pods, reordered, other, duplicate, replaced)
	for i, a := range pods {
		for j, b := range pods {
			want, got := lifecycleEvents(a, b, false), lifecycleEvents(a, b, true)
			if !reflect.DeepEqual(want, got) {
				t.Fatalf("events changed for transition %d -> %d: want %v, got %v", i, j, want, got)
			}
		}
	}
	if got := testing.AllocsPerRun(100, func() { lifecycleEvents(pods[3], pods[4], true) }); got != 0 {
		t.Fatalf("allocated %v times for unchanged running pod", got)
	}
}

func BenchmarkVK8SLifecycle(b *testing.B) {
	for _, n := range []int{1, 8, 32} {
		old, current := lifecyclePod(n), lifecyclePod(n)
		for _, fast := range []bool{false, true} {
			b.Run(fmt.Sprintf("containers=%d/fast=%v", n, fast), func(b *testing.B) {
				for b.Loop() {
					lifecycleEvents(old, current, fast)
				}
			})
		}
	}
}
