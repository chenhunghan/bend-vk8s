# Isolated vk8s instances, and testing a release beside an installed one

Status: design, 2026-12-09. Not built yet; docs/STATUS.md section 8 has
the open item.

## Why

A vk8s instance is one home: `$HOME/.vk8s` holds its clusters, assets,
image cache store, layer store and logs. A second instance with another
`HOME` already keeps its own files, but three things are still one per
host, because their host ports are fixed:

| Shared piece | Host ports | Fixed in |
|---|---|---|
| Image cache (`vk8s cache serve`, the cache VM) | 127.0.0.1:15001-15004 | `Plan.mirrors` (src/guest/plan.bend), the hosts.toml a node's containerd reads, and the cache VM's forwards (`Cli.cache_forwards`) |
| Layer filler (`vk8s layers serve`) | 127.0.0.1:32000 | `Ask.port.v2` (src/layers/ask.bend), which the guest's snapshotter asks |
| Node host (`--backend container` on macOS) | 127.0.0.1:16401-16416 | `Nh.port` (src/cli/nodehost.bend) |

A second instance finds these ports taken and uses the first one's
daemons. Its clusters then pull through the other instance's cache and
ask the other instance's filler, and that filler writes into the other
home (it packs layers into `<its home>/.vk8s/clusters/<name>`). So a
release candidate tested beside an installed vk8s either leaves its own
filler untested (`VK8S_LAYERS=0`) or swaps the installed one's daemons.

Port choice for clusters has a smaller gap of the same kind:
`Vk8s.port_taken.v2` avoids ports recorded under its own home and ports
in use, so it can hand out the API port of another home's stopped
cluster, which then cannot start.

Goal: two instances on one host share nothing but the hardware, so a
release candidate runs every gate, filler and cache included, while
another person's installed vk8s keeps running.

## Settings

The instance's ports are settings of the home:

- `VK8S_CACHE_PORT`: the first of four consecutive cache ports.
  Default 15001.
- `VK8S_LAYERS_PORT`: the filler's port. Default 32000.
- `VK8S_NODEHOST_PORT`: the node host's base; slot k is base + k, k in
  1..16. Default 16400.

Unset means the default, so an installed vk8s behaves exactly as today:
same ports, same kernel command lines, no new files.

A non-default value must lie in 32001..32767: above the filler's
default, below the ephemeral range of Linux (32768-60999) and macOS
(49152-65535), and clear of every range in `Ask.port.v2`'s comment. The
three blocks (cache 4 ports, filler 1, node host 17 with the base) must
not overlap. vk8s refuses other values with a message naming the range.

The first command that uses non-default ports writes them to
`~/.vk8s/ports` in that home. Every later command reads that file, and
refuses to run when the environment names different ports ("this home
uses ports ...; unset VK8S_CACHE_PORT or set it to ..."), so the
daemons and the clusters of one home never disagree. No file means the
defaults.

`~/.vk8s/reserved-ports` (optional, one port per line) lists API ports
`Vk8s.port_taken.v2` must also treat as taken. The test harness writes
it from the other home's `cluster.env` files; vk8s itself never writes
it.

## What changes

Host (host/vk8s.bend, src/cli):

- The cache: `vk8s cache serve` forwards host port base+i to the cache
  VM's 15001+i (`Cli.cache_forwards` takes the base). The cache VM and
  its registries are unchanged; only the host side of the forward moves.
  The probe and `cache_ensure` use the home's ports.
- The filler: `vk8s layers serve` listens on the home's port
  (`Ls.main` already takes a port); `layers_serve.ensure` and its probes
  use it.
- The node host forwards base+1..base+16, and its DNAT rules use the
  same numbers (`Nh.port` gets a base).
- Each VM a cluster boots, and the cache VM and node host, get
  `VK8S_CACHE_PORT=` and `VK8S_LAYERS_PORT=` words on the kernel command
  line, only when non-default (`Cli.cmdline_add`, as `Cli.power_word`).
- `port_taken` reads `reserved-ports`.

Guest (src/guest, host/init.bend, host/snapshotter.bend):

- PID 1 writes each hosts.toml with `10.0.2.2:<base+i>` from
  `VK8S_CACHE_PORT` (default 15001, so the default file is byte for byte
  today's).
- PID 1 puts `VK8S_LAYERS_PORT` in the snapshotter's environment, as it
  does `VK8S_LAYERS_ASK`; the snapshotter asks that port, else
  `Ask.port.v2`.
- Container nodes (Linux, `--backend container`) get the same two
  variables in PID 1's environment.

Contracts stay: `Plan.mirrors`, `Ask.port.v2`, `Nh.port` and the frozen
tests that check 15001-15004, 32000 and 16400 + k keep their meaning as
the defaults. New defs take the base (`Plan.mirrors_at`, `Ask.port.v3`,
`Nh.port_at`).

Laws, added under `# Proposed:`:

- `ports.default`: no setting gives 15001, 32000, 16400.
- `ports.range`: a non-default value outside 32001..32767, or blocks
  that overlap, is refused.
- `plan.mirrors_at.default`: `Plan.mirrors_at(15001) == Plan.mirrors()`;
  `plan.mirrors_at.shift`: mirror i of base b has port b + i.
- `cli.cache_forwards_at`: host port base+i to guest port 15001+i.
- `cli.port_words.none`: default ports add nothing to a command line, so
  every default VM's flags stay byte for byte today's.
- `ask.port_v3`: an empty variable gives `Ask.port.v2`; a valid number
  gives that number.
- `nh.port_at.default`: `Nh.port_at(16400, k) == Nh.port(k)`.

Limits: a release binary with non-default ports and older assets would
boot guests that ignore the new words and ask the default ports; the
harness below always pairs a candidate binary with its own assets.
Linux native nodes (systemd units named `vk8s-<name>`, loop devices,
host routes) are still one per host; out of scope here, since the case
we need is a Mac.

## The harness: scripts/isolated.sh

`scripts/isolated.sh [--home DIR] CMD...` runs CMD as a separate
instance:

- `HOME=DIR` (default `$HOME/vk8s-rc`, a durable directory, not /tmp),
  `KUBECONFIG=DIR/.kube/config`, `VK8S_CACHE_PORT=32100`,
  `VK8S_LAYERS_PORT=32110`, `VK8S_NODEHOST_PORT=32200`, and `VK8S_BIN`
  set to the candidate (`out/vk8s`).
- Writes `DIR/.vk8s/reserved-ports` from the real home's
  `.vk8s/clusters/*/cluster.env` (`PORT=` lines), read only.
- Refuses to run when DIR resolves to the real home, when the ports are
  the defaults, or when `VK8S_BIN` resolves to an installed binary
  (`command -v vk8s`).
- Never sends anything to the real home: no `delete`, `cache stop`,
  `layers gc` or pkill there; every pkill in a test it runs matches the
  candidate's path.
- Everything that can delete runs inside it, not beside it: cleanup
  traps, teardown and the load guard (`scripts/isolated.sh
  scripts/bench/guard.sh watch PID`). A process started beside it keeps
  the real HOME, so its `vk8s delete` acts on the real home. On
  2026-12-09 the guard, started that way, deleted every cluster of the
  installed vk8s when load passed its limit. The guard now deletes only
  clusters created while it watched, and only in a home with
  `.vk8s/ports` (tests/guard.sh checks both, with a stub vk8s).

Every release gate on the Mac runs through it: `scripts/regression.sh`,
`scripts/conformance.sh`, `scripts/soak.sh 10 20`, `scripts/uptime.sh
24`, `tests/node_extras.sh` and the test from the release files. They
run with the layer store on (the default), so the candidate's own filler
and cache serve the candidate's clusters for all of them.

## The e2e test: tests/isolation.sh

Two instances, A and B. A is either the real installed home, which the
test only reads (`ISO_A=real`, the Mac case), or a second temporary home
on the default ports that the test creates (CI, where nothing is
installed). B is a temporary home on non-default ports. Both use one
cluster name, `iso`, so a name clash would show.

Checks (each prints PASS/FAIL):

1. Settings: B with a value outside 32001..32767, or with overlapping
   blocks, fails with the range message and creates nothing.
2. `ports` file: after B's first create, `B/.vk8s/ports` names B's
   ports; a command in B with other values fails; A has no such file.
3. B creates `iso` (one control plane and one worker) and runs a pod
   whose image is not in A's or B's stores; the pod runs.
4. B's cache log and B's filler log show that pull and its layer asks;
   A's cache log and filler log gained no line in the meantime (line
   counts before and after, and no line names B's image).
5. A's home is untouched: a listing of `A/.vk8s` (paths, sizes, mtimes),
   taken before B starts and after B ends, differs only in files A's own
   running processes write (its logs and its clusters' VM dirs), and in
   none of B's cluster names or layers.
6. Every one of A's running clusters answers `kubectl get nodes` before,
   during and after B's run, with the same VMM pids.
7. Ports: B's `cluster.env` `PORT=` is in none of `reserved-ports`.
   (That a reserved port is never handed out is a unit test of
   `port_taken` in tests/ports.bend, as a random pick rarely meets one.)
8. B's guest saw its ports: `/etc/containerd/certs.d/docker.io/hosts.toml`
   in B's node names `10.0.2.2:32100`; the snapshotter's environment
   names `VK8S_LAYERS_PORT=32110`.
9. Teardown in B leaves A alone: `vk8s delete iso`, `vk8s cache stop`
   and a filler stop in B; A's cache answers on 15002 (`/v2/`), A's
   filler port accepts a connection, A's clusters still answer.
10. Node host, macOS: B creates a `--backend container` cluster; its
    forward is on 32201, and nothing listens on 16401..16416 from B.

Check 5 and 6 are the guarantee the release work depends on; the test
fails closed when it cannot list A's home or reach A's clusters.

Runs: `scripts/isolated.sh tests/isolation.sh` on the Mac beside the
installed vk8s, and in CI's kvm-regression job with A as a second
temporary home.

## Order

1. Settings, ports file, laws and proofs, host and guest changes, unit
   tests (`tests/ports.bend`, plus cases in tests/plan.bend,
   tests/cli.bend, tests/layers_ask.bend).
2. scripts/isolated.sh and tests/isolation.sh; isolation passes on the
   Mac beside the installed vk8s.
3. Then the release gates of docs/RELEASE.md on the candidate, all
   through scripts/isolated.sh.
