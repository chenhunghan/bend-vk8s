# macOS host stall during multi-node VM tests

**Avoid multi-node VM tests on a Mac you rely on.** Two runs on one
Apple Silicon machine running macOS 27.2.1 (26B131) stalled the host.
Both panics occurred during shutdown, hours after the initial hang.
No fix has been validated. Single-node safety has not been established.

## What the two panic reports show

| Date in 2026 | First observed wait, local time (approx.) | vk8s VM senders in the two waits | Threads in the global wait | Distinct processes in that wait | Shutdown watchdog |
|---|---|---:|---:|---:|---:|
| Dec 12 | 01:00:42 | 9 | 381 | 369 | 210 s |
| Dec 18 | 01:03:10 | 3 | 338 | 319 | 213 s |

The counts come from the panic reports' thread snapshots. Times use the
kernel calendar clock minus each thread's last-run interval. In each
incident exactly one vk8s VM sender slept at the per-socket
`unpdisconnect` wait. The other senders and mDNSResponder slept at
`disconnect` on the same global event. The shutdown samples also show
the VM threads inside sendmsg and mDNSResponder inside close. Both
watchdogs recorded 121 seconds without filesystem shutdown progress.
The panic reports judged swap space and compressor usage OK.

For identification, the kernel UUID in both reports matches the installed
arm64e kernel. Using its executable text base, the two return offsets
7,336,316 and 7,335,932 resolve to calls that pass the sleep labels
`unpdisconnect` and `disconnect`, respectively. The Dec 18 executable
UUID matches the staged binary. Both call sites to its sendmsg stub
come from the VMM's virtual LAN send function.

## Interpretation

The strongest explanation is a stall in macOS Unix-domain socket
disconnects triggered by simultaneous traffic between VMs. The VMM
addresses each datagram to a peer by pathname and requests a nonblocking
send. Apple's [datagram send path](https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/bsd/kern/uipc_usrreq.c#L532-L591)
temporarily connects the socket for a named send and then disconnects
it. The [disconnect code](https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/bsd/kern/uipc_usrreq.c#L1603-L1728)
serializes disconnects globally. It can wait for a per-socket flag to
clear while keeping the global operation in progress. This explains
why unrelated processes can hang closing local sockets. Nonblocking
I/O does not eliminate these internal waits.

The published XNU source provides context. The exact reason the
per-socket wait never finished remains unknown. The evidence does not
implicate the guest libc, prove a memory shortage or identify a
third-party driver. At 01:03:06 on Dec 18 the guard recorded 71% free
memory and a 22 ms DNS probe. Its next lookup could itself get stuck.

## Next validation

Evaluate a Mac LAN transport that avoids a named Unix datagram send
per frame, preserving private peer discovery, permissions and cleanup.
Test on a dedicated host before resuming conformance or uptime on a
work machine. Include both panic reports and shutdown samples in a
private Apple report after reviewing them for sensitive information.
