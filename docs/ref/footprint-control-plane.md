# Single API server measurements, 2026-12-12

Five independent arm64 VMs on one Mac, Kubernetes 1.36.6, awake with
the system pods running. Each received the same ConfigMap exercise
before a concurrent ten-minute idle sample. Each node was Ready at the
end. The control used the local guest from 7ff97c8. CPU sums the VM, layer server and
mirror processes' CPU time as a percentage of one core. MiB sums
their macOS physical footprints at the end of the sample.
SQL counts are deltas of Kine's successful query counter.

| API server configuration | CPU % | MiB | SQL queries | Guest context switches |
| --- | ---: | ---: | ---: | ---: |
| Control | 4.423 | 1180 | 1954 | 1417110 |
| New single-server default | 4.523 | 1169 | 1727 | 1372104 |
| Same flag injected by wrapper | 4.278 | 1128 | 1681 | 1345073 |
| Watch cache off only | 3.645 | 1161 | 2676 | 949100 |
| 27 resource caches off only | 4.198 | 1134 | 2164 | 1252778 |

The control recorded 60 reads and 60 updates of apiServerPeerIPInfo
in etcd_request_duration_seconds_count. Both single-server runs had
zero. Kine queries fell 12–14%. The CPU samples straddle the control.
This establishes less storage activity, with no clear CPU or memory
win. The identity lease remains enabled. Any configured feature gates
take precedence over the default. Revisit this choice if a control
plane ever has multiple API servers.

Disabling the entire watch cache saved about 18% idle CPU here but
increased Kine queries 37%. With four concurrent HTTPS clients and
300 ConfigMaps with 1 KiB values, two batches of 40 ordinary LISTs
had median latencies of 14.22 and 10.33 ms on the control and 26.75
and 22.66 ms without the cache. This is a material cost for active
clusters. Neither cache experiment is part of the peer change.

This is a comparison between local builds after API activity. Absolute
footprints differ from the fresh-boot measurements in
[the earlier report](footprint-2026-12-11.md). It does not measure
total disk bytes written or establish a market ranking.

## Fresh guest pair

The [small cluster example](../examples/low-idle-cpu.yaml) sets
`--watch-cache=false` through the usual values file. Both guests used
the peer change, with sleep disabled. Sampling began two minutes after
CoreDNS rolled out and lasted ten minutes. Both nodes were Ready at
the end. Other tests were active on this host and some lost API
connectivity, so treat these as exploratory results.

| Metric | Default | Example |
| --- | ---: | ---: |
| Watch caches initialized | 57 | 0 |
| CPU, % of one core | 3.756 | 3.086 |
| Physical footprint, MiB | 1120 | 1106 |
| Kine queries | 1690 | 2207 |
| Allocated cluster home, KiB | 114060 | 114336 |

The home measurement excludes the executable and shared guest assets.
The example reduced idle CPU by 18% in this pair. There was no disk
saving. The default at the time retained the watch cache. See the
[new production comparison](production-footprint.md) for the subsequent
change to standalone SQLite VMs.
