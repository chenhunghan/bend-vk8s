package cache

import (
	"fmt"
	"testing"

	v1 "k8s.io/api/core/v1"
	"k8s.io/kubernetes/pkg/volume"
	"k8s.io/kubernetes/pkg/volume/util/operationexecutor"
	"k8s.io/kubernetes/pkg/volume/util/types"
)

func snapshotFixture(volumes, pods int) (*desiredStateOfWorld, *actualStateOfWorld) {
	d := &desiredStateOfWorld{volumesToMount: make(map[v1.UniqueVolumeName]volumeToMount)}
	a := &actualStateOfWorld{attachedVolumes: make(map[v1.UniqueVolumeName]attachedVolume)}
	for i := range volumes {
		name := v1.UniqueVolumeName(fmt.Sprintf("test-%d", i))
		spec := &volume.Spec{Volume: &v1.Volume{Name: string(name)}}
		want := volumeToMount{podsToMount: make(map[types.UniquePodName]podToMount)}
		have := attachedVolume{volumeName: name, spec: spec, mountedPods: make(map[types.UniquePodName]mountedPod)}
		for j := range pods {
			key := types.UniquePodName(fmt.Sprint(j))
			want.podsToMount[key] = podToMount{volumeSpec: spec}
			state := operationexecutor.VolumeMounted
			if j%2 == 1 {
				state = operationexecutor.VolumeMountUncertain
			}
			have.mountedPods[key] = mountedPod{podName: key, volumeSpec: spec, volumeMountStateForPod: state}
		}
		d.volumesToMount[name] = want
		a.attachedVolumes[name] = have
	}
	return d, a
}

type wrappedDesired struct{ DesiredStateOfWorld }
type wrappedActual struct{ ActualStateOfWorld }

func TestVK8SVolumeSnapshots(t *testing.T) {
	var desired [SnapshotCapacity]VolumeToMount
	var actual [SnapshotCapacity]MountedVolume
	for _, tc := range [][2]int{{16, 1}, {1, 18}, {17, 1}, {15, 2}, {2, 1}, {0, 0}, {9, 0}} {
		n, p := tc[0], tc[1]
		d, a := snapshotFixture(n, p)
		for _, wrapped := range []bool{false, true} {
			var ds DesiredStateOfWorld = d
			var as ActualStateOfWorld = a
			if wrapped {
				ds = wrappedDesired{d}
				as = wrappedActual{a}
			}
			list := GetVolumesToMountInto(ds, desired[:])
			mounted := GetAllMountedVolumesInto(as, actual[:])
			if len(list) != n*p || len(mounted) != n*p {
				t.Fatalf("fixture %v: got %d desired, %d mounted", tc, len(list), len(mounted))
			}
			if n*p > 0 && n*p <= SnapshotCapacity && !wrapped && (&list[0] != &desired[0] || &mounted[0] != &actual[0]) {
				t.Fatal("discarded small buffers")
			}
			keys := map[[2]string]bool{}
			for _, v := range list {
				keys[[2]string{string(v.VolumeName), string(v.PodName)}] = true
			}
			for _, v := range mounted {
				key := [2]string{string(v.VolumeName), string(v.PodName)}
				if !keys[key] || v.InnerVolumeSpecName != key[0] {
					t.Fatalf("unexpected volume %v", key)
				}
				delete(keys, key)
			}
			if len(keys) != 0 {
				t.Fatal(keys)
			}
		}
		pending := a.GetUnmountedVolumes()
		if pending == nil || p == 0 && len(pending) != n || p != 0 && len(pending) != 0 {
			t.Fatalf("fixture %v: wrong detach list %v", tc, pending)
		}
	}
}

// CoreDNS and kube-proxy together use three ConfigMaps, six host paths
// and two projected volumes on the default single node.
func TestVK8SVolumeSnapshotsDefault(t *testing.T) {
	d, a := snapshotFixture(11, 1)
	allocs := testing.AllocsPerRun(100, func() {
		var desired [SnapshotCapacity]VolumeToMount
		var actual [SnapshotCapacity]MountedVolume
		if len(GetVolumesToMountInto(d, desired[:0])) != 11 || len(GetAllMountedVolumesInto(a, actual[:0])) != 11 || len(a.GetUnmountedVolumes()) != 0 {
			t.Fatal("wrong volume counts")
		}
	})
	if allocs != 0 {
		t.Fatalf("default volume scans allocated %.0f times per iteration", allocs)
	}
}

func BenchmarkVK8SVolumeSnapshots(b *testing.B) {
	for _, n := range []int{5, 11, 32} {
		d, a := snapshotFixture(n, 1)
		for _, fast := range []bool{false, true} {
			b.Run(fmt.Sprintf("volumes=%d/buffer=%t", n, fast), func(b *testing.B) {
				b.ReportAllocs()
				for range b.N {
					var desired [SnapshotCapacity]VolumeToMount
					var actual [SnapshotCapacity]MountedVolume
					var count int
					if fast {
						count = len(GetVolumesToMountInto(d, desired[:0])) + len(GetAllMountedVolumesInto(a, actual[:0]))
					} else {
						count = len(d.GetVolumesToMount()) + len(a.GetAllMountedVolumes())
					}
					if count != n*2 || len(a.GetUnmountedVolumes()) != 0 {
						b.Fatal(count)
					}
				}
			})
		}
	}
}
