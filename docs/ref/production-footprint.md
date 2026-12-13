# Production defaults on macOS arm64, 2026-12-13

We ran `vk8s create one` with no options in four fresh homes on the
same Mac. Each run downloaded its pinned guest assets and OpenSSL,
connected to the new cluster, and left automatic sleep enabled.
The default VM had two vCPUs and 2,048 MiB. All four runs used
SQLite, the shared layer store and the API watch cache. Each API
server reported 58 watch cache initializations. No local guest
build, local VMM checkout, settings file or resource override was used.

## Results

The release is the production baseline for 75863d7. The candidate is
a local build of main with the new default macOS build settings.
Each row averages two ten-minute awake samples.

| Metric | Release | Candidate | Change | 80% reduction target |
| --- | ---: | ---: | ---: | ---: |
| Host physical memory, MiB | 1,318.5 | 1,225.5 | −7.1% | 263.7 |
| CPU, % of one core | 8.7595 | 8.9140 | +1.8% | 1.7519 |
| Allocated disk, MiB | 439.14 | 312.75 | −28.8% | 87.83 |

Both pairs showed higher CPU for the candidate. Two pairs cannot
establish a long-term difference or isolate the effect of compilation.
These results supersede the tuned profiles for tracking the production
target. They provide no comparison with other distributions.

| Order | Build | Physical MiB | CPU, % of one core | Allocated KiB | Cold start, s |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Release | 1,318 | 8.693 | 450,004 | 53 |
| 2 | Candidate | 1,229 | 8.870 | 320,396 | 52 |
| 3 | Candidate | 1,222 | 8.958 | 320,112 | 52 |
| 4 | Release | 1,319 | 8.826 | 449,356 | 52 |

Cold start includes downloads through CoreDNS rollout and the first pod
listing. We waited two more minutes, then measured ten minutes without
API requests. This finishes before the 900-second sleep timeout.
CPU sums the change in user and system time of all four vk8s processes
(VMM, idle proxy, layer server and mirror). Memory sums their macOS
physical footprints at the end of the window. Disk counts the private
executable, the entire .vk8s directory including downloads, the sparse
data disk's allocated blocks and the isolated kubeconfig, each once.

## Disk breakdown

| Allocated KiB | Release 1 | Candidate 1 | Candidate 2 | Release 2 |
| --- | ---: | ---: | ---: | ---: |
| Executable | 13,192 | 6,336 | 6,336 | 13,192 |
| Guest assets and host libraries | 205,432 | 205,432 | 205,432 | 205,432 |
| Layer store | 118,628 | 83,680 | 83,680 | 118,628 |
| Registry cache | 88,120 | 116 | 116 | 87,196 |
| Cluster state | 24,476 | 24,676 | 24,392 | 24,752 |
| Layer references and kubeconfig | 120 | 120 | 120 | 120 |

The candidate's default writer found libzstd on this Mac. The release
used LZ4. On a host without libzstd the candidate falls back to LZ4.
The earlier registry cleanup accounts for most of the disk difference
at this point in the cluster lifetime. The release also expires cached
blobs later. The pinned assets alone exceed the entire disk target.
Rebuilding guest disks locally does not change the files a normal
install downloads.

## Build and verification

The released v1.36.6-0c159773 Darwin arm64 executable matched our
baseline byte for byte. It was built from f13cee6. The changes through
75863d7 covered documentation, CI and test infrastructure. The
candidate used the runtime at 0005d7a, the default split `-Oz` build
in scripts/build-mac.sh and VMM pin 0x2324e729258ea5021b37b97947af4c3f.
A local Node launcher ran the Bend 2.0.40 JavaScript compiler with a
bounded heap during C emission. Both executable signatures verified.

| Executable | SHA-256 |
| --- | --- |
| Release | `3b00f2283cffe04c8142984b35c28c7317f9f1ba01340e4a85bbd03e304bdccc` |
| Candidate | `58f61d06c39a01a580b7c53d1d967b06cdda07bed4e5f598ddbb63a7db89c99b` |

We ran one VM at a time through scripts/isolated.sh, using separate
homes, kubeconfigs, private executables and isolated service ports.
A local resource guard monitored host pressure, memory, swap, process
count and VM count. After each window, readiness, 30 pod lists, new
pod IPv4 and DNS, and shared snapshot Usage passed. One batch of ten
lists on the candidate took 0.919 seconds. The other eleven batches
across both builds took 0.256–0.285 seconds. The system pods kept zero
restarts. Cleanup removed the test context, VM and background processes
before the next boot.

## Repeating the default benchmark

From the repository root on macOS, with out/vk8s built, run

```sh
scripts/isolated.sh --home "$(mktemp -d)" scripts/bench/lightest.sh vk8s
```

The benchmark uses the same bare create and two-minute settle followed
by ten awake minutes. It measures nginx startup after the idle window.
The runs above used the functional checks instead. The benchmark drops
inherited vk8s tuning and local asset overrides. Use the separate
`vk8s-local` profile for development assets and explicit VM sizes.
