# macOS host stall during multi-node VM tests

**Avoid multi-node VM tests on a Mac you rely on.** Two runs on one
Apple Silicon machine running macOS 27.2.1 (26B131) stalled the host.
Both panics occurred during shutdown, hours after the initial hang.
The December 20 production build passed both certified suites and the
24-hour test on that Mac. A recurrence remains possible.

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

## December 20 validation

With the owner's approval, we tested the updated build on the affected
Mac under an isolated home with the repository guard. We did not rerun
the old sender. During three-node conformance each VM had a receiver
and two dedicated peer senders. A separate two-node test served HTTP
across nodes before and after replacing a worker at the same address.
The control plane kept its PID and opened a new sender for the replacement.
The [release checks](../STATUS.md#december-20-production-release)
completed without another host stall. Monitoring was local. We had no
independent off-host trace or second Mac to establish the kernel cause.

## Connected senders in 4ed635e

The December 18 prerelease executables predate this change. The macOS host
builder applies `scripts/patches/lan-connected.patch` to an isolated
copy of the pinned VMM. Linux production builds keep their original
named send path. No new CLI option or guest asset is required.
The sender table holds up to 256 active peers per VM. A process file
limit can reduce that capacity. On exhaustion the VMM reports the
limit once and drops frames for additional peers.

`python3 tests/lan_sender.py` extracts the sender from the actual
compacted host effect. On macOS it uses simulated system calls only.
Linux CI also exercises the connected implementation with real local
sockets. Neither test establishes that the Mac kernel stall is fixed.
Restart every VM in a cluster on the updated build before testing it.

## Transport design

Keep the existing receive socket at each VM's MAC address. Add a
separate, persistent, connected transmit socket for each outgoing peer
on macOS. A three-node LAN would have three receivers and up to six
senders. Never connect the shared receiver to a peer. It must still
accept packets from all peers.

1. Open a sender lazily on the first frame to a peer. Keep it
   nonblocking and close-on-exec. Use the existing trusted 0700 LAN
   directory and 0600 permissions. Bind a unique short sender name
   outside the `.sock` discovery pattern. The source name must remain
   distinct in recvfrom because the receiver uses it to reassemble
   fragments. Verify name retention before relying on unlink after bind.
2. Connect once. Send ordinary frames and every fragment with a null
   destination and zero address length. Keep broadcasts on the same
   per-peer path. An address on a send to an already connected datagram
   socket can produce EISCONN. Never fall back to a named send.
3. Keep the connection on queue pressure. Drop the frame as today.
   On peer disappearance or replacement, invalidate its sender and
   reconnect on the next frame. Discard incomplete frames across a
   reconnect. Bound descriptors against the supported peer count and
   host limit. Reject unsupported capacity explicitly rather than
   disconnecting and reconnecting continuously under load.
4. Serialize sends and teardown for each sender. Remove only names
   this VM owns. Keep the current packet format and check both upgrade
   directions. Require a full LAN restart to take the mitigation into
   use because any old sender still follows the original path.

This removes the per-datagram disconnect in the published XNU code.
[Socket teardown](https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/bsd/kern/uipc_usrreq.c#L1076-L1128)
still uses the global disconnect mechanism. If lifecycle testing shows
the same stall, move the Mac data path off Unix sockets entirely.
Increasing socket buffers, adding timeouts or reducing the VM count
cannot establish that the affected path is gone.

## Original verification plan

An offline probe replaced sendmsg with a recorder in the pinned
0x2324e729 VMM and compared the current sender with a simulated
already-connected descriptor. For 64, 1500, 2048, 2049, 65536 and
65600 bytes the two variants emitted identical concatenated bytes and
1, 1, 1, 2, 33 and 33 datagrams respectively. Named sends fell to
zero. This covers packet formation only. No live socket or VM ran.

The original plan for transport changes follows. The results above cover only the checks actually run.

- Instrument the built transport in tests. Require zero named LAN
  sends, zero sends from a receiver, and one connect per healthy
  directed peer over repeated traffic. Check both small and fragmented
  sends, broadcasts, absent peers, backpressure and descriptor limits.
- On Linux CI, exercise the candidate path with real sockets and
  independent processes. Interleave fragments from two senders, kill
  and replace a peer at the same path, and verify byte integrity,
  directory cleanup, no stale deliveries and bounded descriptor use.
- On a disposable Apple Silicon Mac with independent monitoring,
  verify the candidate only. Check the same socket cases, then
  concurrent traffic in both directions among at least three nodes,
  sleep, wake, join, delete and restart during traffic. Monitor DNS
  and unrelated local socket operations from outside the workload.
  Keep diagnostics off-host. A local timeout cannot rescue a kernel
  wait. Do not reproduce the original workload on a daily-use Mac.
- Run the repo gates on the final pinned binaries, including isolated
  regression and certified conformance in both modes, soak and an
  uninterrupted 24-hour uptime test. Compare throughput, CPU and
  memory against recorded baselines. Treat any repeat of either
  prolonged disconnect wait as a release blocker.
