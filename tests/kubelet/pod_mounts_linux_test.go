//go:build linux

package cm

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

type scanManager struct {
	CgroupManager
	visits int
}

func (m *scanManager) Name(n CgroupName) string {
	m.visits++
	return n.ToCgroupfs()
}

func (*scanManager) CgroupName(s string) CgroupName {
	return ParseCgroupfsToCgroupName(s)
}

func scanFixture(tb testing.TB, controllers int) (*podContainerManagerImpl, *scanManager, string) {
	tb.Helper()
	root := tb.TempDir()
	mounts := map[string]string{}
	for i := range controllers {
		mounts[fmt.Sprint(i)] = root
	}
	manager := &scanManager{}
	pods := &podContainerManagerImpl{
		cgroupManager: manager,
		subsystems:    &CgroupSubsystems{MountPoints: mounts},
		qosContainersInfo: QOSContainersInfo{
			Guaranteed: CgroupName{"kubepods"},
			Burstable:  CgroupName{"kubepods", "burstable"},
			BestEffort: CgroupName{"kubepods", "besteffort"},
		},
	}
	for _, p := range []string{"kubepods/pod1", "kubepods/burstable/pod2", "kubepods/besteffort/pod3"} {
		if err := os.MkdirAll(filepath.Join(root, p), 0755); err != nil {
			tb.Fatal(err)
		}
	}
	return pods, manager, root
}

func TestVK8SPodMounts(t *testing.T) {
	pods, m, root := scanFixture(t, 8)
	extra := t.TempDir()
	pods.subsystems.MountPoints["second"] = extra
	if err := os.MkdirAll(filepath.Join(extra, "kubepods/pod4"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, "kubepods/pod1"), filepath.Join(extra, "kubepods/pod5")); err != nil {
		t.Fatal(err)
	}
	found, err := pods.GetAllPodsFromCgroups()
	if err != nil || len(found) != 4 || found["1"] == nil || found["2"] == nil || found["3"] == nil || found["4"] == nil || m.visits != 6 {
		t.Fatalf("first scan %v visits=%d err=%v", found, m.visits, err)
	}
	if err := os.Rename(filepath.Join(root, "kubepods/pod1"), filepath.Join(root, "kubepods/pod6")); err != nil {
		t.Fatal(err)
	}
	found, err = pods.GetAllPodsFromCgroups()
	if err != nil || len(found) != 4 || found["1"] != nil || found["6"] == nil || m.visits != 12 {
		t.Fatalf("second scan %v visits=%d err=%v", found, m.visits, err)
	}
	if err := os.WriteFile(filepath.Join(extra, "kubepods/burstable"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := pods.GetAllPodsFromCgroups(); err == nil {
		t.Fatal("ignored non-directory error")
	}
}

func BenchmarkVK8SPodMounts(b *testing.B) {
	for _, n := range []int{1, 8} {
		b.Run(fmt.Sprint(n), func(b *testing.B) {
			pods, _, root := scanFixture(b, n)
			for _, q := range []string{"", "burstable", "besteffort"} {
				for i := range 60 {
					if err := os.WriteFile(filepath.Join(root, "kubepods", q, fmt.Sprintf("controller.%d", i)), nil, 0600); err != nil {
						b.Fatal(err)
					}
				}
			}
			b.ReportAllocs()
			b.ResetTimer()
			for range b.N {
				found, err := pods.GetAllPodsFromCgroups()
				if err != nil || len(found) != 3 {
					b.Fatal(found, err)
				}
			}
		})
	}
}
