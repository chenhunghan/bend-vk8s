# Published vk8s and K3s on Apple Silicon, December 20, 2026

| Median | vk8s | K3s in Lima, tuned | K3s in Lima, default | K3s in Apple container |
|---|---:|---:|---:|---:|
| Idle memory (MiB) | **542** | 2136 | 3039 | 2114 |
| Idle CPU (% of one core) | **3.37** | 9.68 | 14.85 | 13.78 |
| Idle disk after downloads (MiB) | **64.16** | 1542.55 | 7074.48 | 2284.52 |
| Disk before create (MiB) | 4.727 | **0.004** | **0.004** | 29.184 |
| Memory with nginx (MiB) | **1051** | 2545 | 3408 | 2481 |
| Disk with nginx (MiB) | **345** | 1609 | 7140 | 2365 |
| Create to node Ready (s) | **22.6** | 62.1 | 95.0 | 61.1 |
| Create to CoreDNS Available (s) | **26.1** | 75.2 | 113.3 | 65.0 |
| First nginx deployment (s) | 8.7 | **7.4** | 7.9 | 8.3 |
| Repeat nginx deployment (s) | 0.7 | **0.4** | **0.4** | 0.8 |
| Delete (s) | 1.5 | 0.4 | **0.3** | 0.6 |
| Disk after delete (MiB) | **126** | 393 | 3420 | 1438 |

## Method

One Apple M5 Pro, 15 cores, 48 GiB, macOS 27.2.1 (26B131). We ran
`scripts/bench/lightest.sh TOOL 2 10` inside isolated homes with
`scripts/bench/guard.sh`. Three successful runs per configuration,
grouped in table order from 01:30 to 04:53 EET. Each started with a
fresh state directory. Unrelated applications and existing vk8s services
remained on the Mac. We measured only the benchmark processes. Network
speed, background activity and order can affect these results.

- **vk8s** used the [published ARM64 executable](https://github.com/chenhunghan/bend-vk8s/releases/tag/v1.36.6-b10d09b0)
  from 4ed635e, upstream Kubernetes v1.36.6, SQLite, two vCPUs and
  2 GiB. Bare `vk8s create bl` fetched the pinned guest and OpenSSL.
  The default 900-second idle timer stayed on. All 27 host-side state
  observations per run showed a running cluster. We used no local guest
  overrides or optional performance settings.
- **Lima 2.3.1** supplied four vCPUs and 4 GiB for each template.
  [Tuned](../../scripts/bench/lima-k3s-tuned.yaml) used Alpine 3.24.4
  and K3s v1.37.2+k3s1 without Traefik, ServiceLB or metrics-server.
  The verified K3s binary and installer were staged before timing.
  Two additional starts timed out waiting for K3s. We retained the
  successful runs for the medians and excluded the timeouts. The
  stock `template:k3s` used Ubuntu 26.04 and K3s v1.37.4+k3s1.
- **kiac 0.14.0** used Apple container 1.7.1, K3s v1.37.0+k3s1,
  four vCPUs, 4 GiB and `--no-lb --no-metrics`. Each pass used a
  new application root and installed its kernel before timing. The
  script ran kubectl inside the node. Apple services count toward
  memory and CPU and five processes remained after cluster deletion.
  We stopped the services between passes.

After the node was Ready and CoreDNS reported an available replica,
we waited two minutes and measured ten minutes of idle CPU time.
CPU is summed process CPU seconds divided by 600, as a percentage of
one core. Memory is the sum of macOS physical footprints at the end.
The same pinned nginx image ran in every pass. Repeat time is the
median of five warm deployments per pass. We measured memory again
after a minute with nginx available. Delete time ends when the command
returns. Disk and remaining processes were sampled ten seconds later.

Allocated disk includes the private vk8s executable, state and kubeconfig,
both Lima state and download cache, or the Apple container application
root. It excludes installed competitor executables and the tuned Lima
installer cache (about 81 MiB). Before-create sizes reflect different
starting points. The first pod adds cached image data and writable
state. One vk8s process remained after delete, before cache cleanup.

## Interpretation

Against the [historical production baseline](production-footprint.md)
of 1,318.5 MiB, 8.7595% and 439.14 MiB, the new idle medians are
58.9% lower for memory, 61.5% lower for CPU and 85.4% lower for disk.
That compares an earlier mean with current medians on different dates.
The shared Kubernetes executable, compact guest images and free-page
reporting are all enabled together. This test cannot assign the savings
to individual changes.

The smaller VM and different guest services limit comparisons between
products. The first pod took longer on vk8s than on Lima, and vk8s
retained a cache after deletion. The November [first round](bench-round1.md)
used different capacity settings, download caches and sleep policy.
These results cover a single node and a small deployment on one Mac.

## Per-pass output

The CPU and memory configuration columns record the absence of overrides.
The settings above give the actual VM sizes.

```csv
pass,tool,cpus,mem_mib,server,ready_s,dns_s,idle_fp_mib,idle_rss_mib,idle_cpu_pct,disk_before_mib,disk_idle_mib,nginx_s,nginx_again_s,disk_pod_mib,pod_fp_mib,pod_rss_mib,delete_s,left_procs,disk_after_mib
1,vk8s,default,default,v1.36.6,22.4,24.9,543,562,3.4050,4.727,64.160,8.7,.7,345.223,1051,1074,1.5,1,126.152
2,vk8s,default,default,v1.36.6,22.6,26.1,542,563,3.2600,4.727,63.961,9.3,.7,326.586,1047,1019,1.5,1,126.121
3,vk8s,default,default,v1.36.6,23.2,26.8,537,558,3.3700,4.727,64.164,8.7,.7,345.957,1054,1077,1.5,1,126.746
1,lima-k3s-tuned,default,default,v1.37.2+k3s1,62.5,75.2,2124,3131,9.9533,0.004,1543.441,8.0,.4,1609.508,2545,3781,.4,0,392.836
2,lima-k3s-tuned,default,default,v1.37.2+k3s1,62.1,73.9,2173,3149,9.5150,0.004,1542.551,7.3,.4,1608.535,2570,3805,.5,0,393.129
3,lima-k3s-tuned,default,default,v1.37.2+k3s1,61.5,77.5,2136,3132,9.6767,0.004,1530.645,7.4,.4,1596.539,2529,3778,.4,0,385.750
1,lima-k3s,default,default,v1.37.4+k3s1,95.0,113.3,3039,4868,14.9750,0.004,7075.887,7.9,.4,7141.773,3408,5504,.3,0,3419.770
2,lima-k3s,default,default,v1.37.4+k3s1,95.8,116.2,3066,4888,14.8533,0.004,7074.477,7.4,.4,7140.406,3384,5479,.3,0,3420.504
3,lima-k3s,default,default,v1.37.4+k3s1,95.0,113.3,3018,3812,13.3633,0.004,7063.285,7.9,.4,7129.160,3416,4602,.3,0,3408.973
1,kiac-k3s,default,default,v1.37.0+k3s1,61.1,63.4,2114,3018,13.6317,29.184,2284.039,8.3,.8,2365.086,2481,3698,.6,5,1437.578
2,kiac-k3s,default,default,v1.37.0+k3s1,60.9,65.6,2106,3011,13.7833,29.184,2284.520,8.9,.8,2365.426,2490,3717,.6,5,1437.621
3,kiac-k3s,default,default,v1.37.0+k3s1,63.8,65.0,2127,3045,13.7867,29.184,2284.992,8.3,.5,2373.320,2479,3724,.6,5,1438.125
```
