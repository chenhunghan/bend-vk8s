// Runs as a child of the disposable initramfs in guest-window.sh.
// Never change the kernel setting outside that guest.
package main

import (
	"encoding/binary"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func must(err error) {
	if err != nil {
		panic(err)
	}
}

func read(file string) string {
	b, e := os.ReadFile(file)
	must(e)
	return string(b)
}

func hex(s string) int64 {
	v, e := strconv.ParseInt(s, 16, 64)
	must(e)
	return v
}

// Limit stdout to one page so even the shorter help texts stall in a
// write. Keep each process stopped until the last command is sampled.
func measure(name string, union map[int64]bool, blocks map[uint64]bool) func() {
	pipe, w, e := os.Pipe()
	must(e)

	const setPipeSize = 1031
	_, _, errno := syscall.Syscall(syscall.SYS_FCNTL, w.Fd(), setPipeSize, 4096)
	if errno != 0 {
		panic(errno)
	}
	c := exec.Command("/node/kubelet", "--help")
	c.Args[0] = "/node/" + name
	c.Stdout = w
	c.Stderr = os.Stderr
	t := time.Now()
	must(c.Start())

	w.Close()
	_, e = io.ReadFull(pipe, make([]byte, 1))
	must(e)
	must(c.Process.Signal(syscall.SIGSTOP))
	elapsed := time.Since(t)
	var ws syscall.WaitStatus
	_, e = syscall.Wait4(c.Process.Pid, &ws, syscall.WUNTRACED, nil)
	must(e)
	if !ws.Stopped() {
		panic("failed to pause")
	}
	base := fmt.Sprintf("/proc/%d/", c.Process.Pid)
	stat := strings.Fields(read(base + "stat"))
	pages, e := os.Open(base + "pagemap")
	must(e)
	defer pages.Close()
	count := 0
	for _, l := range strings.Split(read(base+"maps"), "\n") {
		if !strings.HasSuffix(l, "/node/kubelet") {
			continue
		}
		f := strings.Fields(l)
		bounds := strings.Split(f[0], "-")
		a, z := hex(bounds[0]), hex(bounds[1])
		off := hex(f[2])
		entries := make([]byte, (z-a)/4096*8)
		_, e := pages.ReadAt(entries, a/4096*8)
		must(e)
		for i := 0; i < len(entries); i += 8 {
			// Include present file pages. Private copies belong to the process.
			const present, filePage uint64 = 1 << 63, 1 << 61
			if flags := binary.LittleEndian.Uint64(entries[i:]); flags&(present|filePage) == present|filePage {
				union[off/4096+int64(i/8)] = true
				pfn := flags & ((1 << 55) - 1)
				if pfn == 0 {
					panic("PFN unavailable")
				}
				// Four adjacent guest frames occupy one 16 KiB host page.
				blocks[pfn/4] = true
				count++
			}
		}
	}
	if count == 0 {
		panic("missing pages")
	}
	fmt.Println(name, count*4, "KiB", stat[9], stat[11], "faults", elapsed)
	return func() {
		must(c.Process.Kill())
		c.Wait()
		pipe.Close()
	}
}

func dropUnmapped() {
	const dontNeed = 4
	f, e := os.Open("/node/kubelet")
	must(e)
	defer f.Close()
	_, _, errno := syscall.Syscall6(syscall.SYS_FADVISE64, f.Fd(), 0, 0, dontNeed, 0, 0)
	if errno != 0 {
		panic(errno)
	}
}

func run(size string) {
	dropUnmapped()
	blocks := map[uint64]bool{}
	union := map[int64]bool{}
	for _, cmd := range []string{"kube-apiserver", "kube-controller-manager", "kubelet", "kube-proxy"} {
		cleanup := measure(cmd, union, blocks)
		defer cleanup()
	}
	dropUnmapped()
	fmt.Println("window", size, "union", len(union)*4, "KiB host blocks", len(blocks)*16, "KiB")
	// Keep the commands resident through the host's nine-second sample.
	time.Sleep(11 * time.Second)
	for _, l := range strings.Split(read("/proc/meminfo"), "\n") {
		if strings.HasPrefix(l, "Cached:") || strings.HasPrefix(l, "MemFree:") {
			fmt.Println(l)
		}
	}
}

func main() {
	if os.Getppid() != 1 || os.Getpagesize() != 4096 || !strings.Contains(" "+read("/proc/cmdline")+" ", " rdinit=/measure ") {
		panic("requires a 4 KiB guest booted by guest-window.sh")
	}
	path := "/sys/kernel/debug/fault_around_bytes"
	original := strings.TrimSpace(read(path))
	fmt.Println("initial", original)
	if original != "65536" {
		panic("unexpected default")
	}
	size := os.Getenv("WINDOW")
	if size != "65536" && size != "16384" && size != "4096" {
		panic("window")
	}
	must(os.WriteFile(path, []byte(size+"\n"), 0600))
	if strings.TrimSpace(read(path)) != size {
		panic("readback")
	}
	run(size)
	fmt.Println("WINDOW-OK")
}
