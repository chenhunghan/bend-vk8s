// Copied into the pinned cAdvisor package by tests/proxy_multicall.sh.
package common

import (
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/opencontainers/cgroups"
)

func TestVK8SCounter(t *testing.T) {
	previous := cgroups.TestMode
	cgroups.TestMode = true
	defer func() { cgroups.TestMode = previous }()
	dir := t.TempDir()
	const file = "memory.max"
	write := func(data string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, file), []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		got, err := cgroups.ReadFile(dir, file)
		if err != nil || got != data {
			t.Fatalf("ReadFile for %d bytes returned %d bytes, %v", len(data), len(got), err)
		}
		if readString(dir, file) != strings.TrimSpace(data) {
			t.Fatalf("readString changed contents for %d bytes", len(data))
		}
	}
	for _, name := range []string{file, "."} {
		if _, err := cgroups.ReadFile(dir, name); err == nil {
			t.Fatalf("expected read error for %q", name)
		}
		if readString(dir, name) != "" {
			t.Fatalf("expected empty result for %q", name)
		}
	}
	for _, n := range []int{0, 1, 511, 512, 513, 1024, 32769} {
		write(strings.Repeat("x", n))
	}
	write(" \t\xff\x00\n")
	write("max\n")
	if readUInt64(dir, file) != math.MaxUint64 {
		t.Fatal("unlimited counter")
	}
	write(" 42\n")
	if readUInt64(dir, file) != 42 {
		t.Fatal("updated counter")
	}
}

func BenchmarkVK8SCounter(b *testing.B) {
	const dir = "/sys/fs/cgroup"
	const file = "cgroup.controllers"
	data, err := os.ReadFile(filepath.Join(dir, file))
	if os.IsNotExist(err) {
		b.Skip("requires cgroup v2")
	}
	if err != nil {
		b.Fatal(err)
	}
	raw := string(data)
	trimmed := strings.TrimSpace(raw)
	b.Run("cgroups", func(b *testing.B) {
		b.ReportAllocs()
		for i := 0; i < b.N; i++ {
			if got, err := cgroups.ReadFile(dir, file); err != nil || got != raw {
				b.Fatalf("got %q, %v", got, err)
			}
		}
	})
	b.Run("cadvisor", func(b *testing.B) {
		b.ReportAllocs()
		for i := 0; i < b.N; i++ {
			if got := readString(dir, file); got != trimmed {
				b.Fatalf("got %q", got)
			}
		}
	})
}
