#!/usr/bin/env bash
# macOS: one single-node cluster per tool, clean install, same steps
# (docs/GOAL.md section 10, "Measure against lima"; docs/ref/bench-plan.md
# product lane, scenarios 1, 2, 3 and 8).
#   scripts/bench/lightest.sh TOOL [SETTLE_MIN=10] [MEASURE_MIN=10]
#   TOOL: vk8s | vk8s-local | vk8s-container | vk8s-low-idle | lima-k3s (lima's own template, the
#   shipped default) | lima-k3s-tuned (scripts/bench/lima-k3s-tuned.yaml)
#   | kiac-k3s
#   vk8s runs bare create, with the binary's pinned downloads, the normal
#   connection and sleep policy, and a two-minute settle by default.
#   CPUS and MEM_MIB select matched capacity only for the other tools.
#   vk8s-local uses a guest build. The vk8s-low-idle profile
#   defaults to one vCPU and 1536 MiB, limits Go parallelism to one
#   and disables the API watch cache. Compare with vk8s-local using
#   the same guest assets to isolate runtime changes.
# For vk8s use scripts/isolated.sh --home /fresh/directory scripts/bench/lightest.sh vk8s
# Other vk8s profiles also require VK8S_ASSETS=/absolute/guest/build.
# Disk includes the private executable and the single-node guest assets.
# Steps: reset (no cluster, no image cached by the tool; installed
# assets and lima's downloaded guest image stay), create (timed to node Ready and to CoreDNS Available), settle,
# measure idle over MEASURE_MIN, first nginx pod (timed to Available;
# then deleted and created again on the warm node), measure, delete (timed), then what is left: processes and disk.
# A measurement: summed phys_footprint and RSS of the tool's process set
# (found by executable, see procs), its CPU time over the window, and the
# allocated disk of its state dirs. Finish the vk8s sample before the
# 15-minute sleep timeout. Local profiles disable sleep.
# Run one tool at a time: lima's VM lives in a
# com.apple.Virtualization.VirtualMachine process that any other
# Virtualization.framework VM would share a name with.
# Prints a CSV header and one line on stdout; progress on stderr.
set -uo pipefail
cd "$(dirname "$0")/../.."
tool=${1:?tool}; settle=${2:-10}; window=${3:-10}
# SKIP (env or the file out/bench/skip): a regex of tools a driver leaves out
skip=${SKIP:-$(cat out/bench/skip 2>/dev/null)}
if [ -n "$skip" ] && echo "$tool" | grep -Eq "^($skip)$"; then echo "lightest.sh: $tool skipped" >&2; exit 0; fi
v=${VK8S_BIN:-$PWD/out/vk8s}
if [[ $tool == vk8s ]]; then
  settle=${2:-2}
  unset CPUS MEM_MIB
  # Only the private executable and isolation settings cross this boundary.
  for key in "${!VK8S_@}"; do
    case "$key" in
      VK8S_BIN|VK8S_ISOLATED_FROM|VK8S_CACHE_PORT|VK8S_LAYERS_PORT|VK8S_NODEHOST_PORT) ;;
      *) unset "$key" ;;
    esac
  done
else
  export VK8S_IDLE_SLEEP=0
fi
if [[ ! $settle =~ ^(0|[1-9][0-9]*)$ || ! $window =~ ^[1-9][0-9]*$ ]]; then
  echo "expected nonnegative settle minutes and positive measurement minutes" >&2
  exit 2
fi
name=bl
nginx=docker.io/library/nginx@sha256:6784fb0834aa7dbbe12e3d7471e69c290df3e6ba810dc38b34ae33d3c1c05f7d
say() { echo "[$(date +%H:%M:%S)] $*" >&2; }
now() { perl -MTime::HiRes=time -e 'printf "%d\n", time*1000'; }
secs() { echo "scale=1; ($2 - $1) / 1000" | bc; }

case $tool in
  vk8s|vk8s-local|vk8s-container|vk8s-low-idle)
    if [[ $tool == vk8s-low-idle ]]; then
      : "${CPUS:=1}" "${MEM_MIB:=1536}"
      export VK8S_GOMAXPROCS=1
      unset VK8S_PIN_SERVICES VK8S_TIMER_SLACK_MS
    fi
    # Never reset the caller's cache or signal another copy of vk8s.
    state=$HOME/.vk8s
    if [[ -z ${VK8S_ISOLATED_FROM:-} || $HOME == "$VK8S_ISOLATED_FROM" ||
          -L $state || ! -f $state/reserved-ports ]]; then
      say "use scripts/isolated.sh with a fresh --home"
      exit 2
    fi
    shopt -s dotglob nullglob
    entries=("$state"/*)
    shopt -u dotglob nullglob
    [[ ${#entries[@]} == 1 ]] || { say "use a fresh --home"; exit 2; }
    dirs=("$state")
    if [[ $tool == vk8s ]]; then
      if (( settle >= 15 || window >= 15 || settle + window >= 15 )); then
        say "settle and measurement must finish before the default 15-minute sleep"
        exit 2
      fi
      [[ ${KUBECONFIG:-} == "$HOME/.kube/config" && ! -L $HOME/.kube && ! -e $KUBECONFIG && ! -L $KUBECONFIG ]] ||
        { say "use a fresh isolated kubeconfig"; exit 2; }
      # Downloads and the executable are already under .vk8s.
      dirs+=("$HOME/.kube")
    else
      [[ ${VK8S_ASSETS:-} == /* ]] || { say "use absolute VK8S_ASSETS for local builds"; exit 2; }
      for asset in Image vk8s.cpio base.img data.img node.img control-plane.img host; do
        file=$VK8S_ASSETS/$asset
        [[ $asset == host && ! -d $file ]] && continue
        [[ -e $file ]] || { say "missing $file"; exit 2; }
        dirs+=("$file")
      done
    fi
    mkdir "$state/bench" && cp "$v" "$state/bench/vk8s" || exit 1
    export VK8S_BIN=$state/bench/vk8s VK8S=$state/bench/vk8s
    v=$VK8S_BIN
    exe=
    limited() { perl -e 'alarm shift; exec @ARGV or die $!' "$@"; }
    k() { limited 140 "$v" connect "$name" -- kubectl --request-timeout=125s "$@"; }
    create() {
      if [[ $tool == vk8s ]]; then
        limited 600 "$v" create "$name"
        return
      fi
      local -a args=(create "$name" --connect=false)
      case $tool in
        vk8s-container) args+=(--backend container) ;;
        vk8s-low-idle) args+=(-f docs/examples/low-idle-cpu.yaml) ;;
      esac
      [[ -z ${CPUS:-} ]] || args+=(--cpus "$CPUS")
      [[ -z ${MEM_MIB:-} ]] || args+=(--memory "$MEM_MIB")
      limited 600 "$v" "${args[@]}"
    }
    delete() { limited 90 "$v" delete "$name"; }
    reset() { :; }
    cleanup() {
      local p
      trap - EXIT
      if [[ $deleted == no ]]; then delete >&2 || say "delete failed in $HOME"; fi
      limited 20 "$v" cache stop >&2 || say "cache stop failed"
      # Only the private executable can belong to this run.
      for p in $(procs); do
        if [[ $(ps -p "$p" -o comm=) == "$v" ]]; then kill -TERM "$p"; fi
      done
    } ;;
  lima-k3s|lima-k3s-tuned)
    tpl=template:k3s; [ "$tool" = lima-k3s-tuned ] && tpl=$PWD/scripts/bench/lima-k3s-tuned.yaml
    exe='/limactl$|/com\.apple\.Virtualization\.VirtualMachine$'
    dirs=("$HOME/.lima" "$HOME/Library/Caches/lima")
    k() { KUBECONFIG=$HOME/.lima/$name/copied-from-guest/kubeconfig.yaml kubectl "$@"; }
    create() {
      limactl start --name="$name" --tty=false ${CPUS:+--cpus $CPUS} \
        ${MEM_MIB:+--memory $(echo "scale=2; $MEM_MIB / 1024" | bc)} "$tpl"
    }
    delete() { limactl delete -f "$name"; }
    # the tuned template installs k3s from a host copy (not timed)
    seed() {
      local d=$HOME/Library/Caches/vk8s-bench/k3s rel=https://github.com/k3s-io/k3s/releases/download/v1.37.2%2Bk3s1
      [ -s "$d/k3s-arm64" ] && [ -s "$d/install.sh" ] && return
      mkdir -p "$d" && ( cd "$d" && curl -fsSLO "$rel/k3s-arm64" && curl -fsSLO "$rel/sha256sum-arm64.txt" &&
        grep ' k3s-arm64$' sha256sum-arm64.txt | shasum -a 256 -c >/dev/null && curl -fsSL -o install.sh https://get.k3s.io )
    }
    reset() { limactl delete -f "$name" >/dev/null 2>&1; [ "$tool" = lima-k3s ] || seed; } ;;
  kiac-k3s)
    # k3s on Apple's container runtime, one VM per node (kiac, from
    # github.com/saiyam1814/kiac releases, in KIAC or the bench cache).
    # Tuned like lima-k3s-tuned: no LoadBalancer, no metrics-server.
    # kubectl runs in the node: on this Mac vmnet gave the host no route
    # to the node's address. apple/container's own daemons run before and
    # after and are counted in the process set.
    kiac=${KIAC:-$HOME/Library/Caches/vk8s-bench/kiac/kiac}
    exe='/kiac$|/container-(apiserver|network-vmnet|core-images|runtime-linux)$|/cluster-hoststore$|/machine-apiserver$|/com\.apple\.Virtualization\.VirtualMachine$'
    dirs=("$HOME/Library/Application Support/com.apple.container")
    k() { container exec "kiac-$name-control-plane" kubectl "$@"; }
    create() {
      "$kiac" create cluster --name "$name" --distro k3s --no-lb --no-metrics \
        ${CPUS:+--cpus $CPUS} ${MEM_MIB:+--cp-memory ${MEM_MIB}M}
    }
    delete() { "$kiac" delete cluster --name "$name"; }
    reset() { "$kiac" delete cluster --name "$name" >/dev/null 2>&1; }
    vms() { ps -axo comm= | grep -c '/com\.apple\.Virtualization\.VirtualMachine$'; } ;;
  *) echo "lightest.sh: unknown tool $tool" >&2; exit 2 ;;
esac

# PIDs whose executable is the tool's (ps comm is the full path on macOS)
procs() {
  ps -axww -o pid=,comm= | EXACT=$v awk -v re="$exe" '{
    p=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
    if (re == "" ? $0 == ENVIRON["EXACT"] : $0 ~ re) print p
  }' | sort -n
}
# phys_footprint and RSS in MiB, summed over the PIDs given
mem() {
  [ "$#" -gt 0 ] || return 1
  local fp=0 rss=0 p f r
  for p in "$@"; do
    f=$(footprint "$p" 2>/dev/null | sed -n 's/.*phys_footprint: *\([0-9.]*\) *\([KMG]B\).*/\1 \2/p' | head -1)
    case $f in
      *GB) fp=$(echo "$fp + ${f% GB} * 1024" | bc) ;;
      *MB) fp=$(echo "$fp + ${f% MB}" | bc) ;;
      *KB) fp=$(echo "$fp + ${f% KB} / 1024" | bc) ;;
      *) return 1 ;;
    esac
    r=$(ps -o rss= -p "$p" 2>/dev/null) || return 1
    [[ $r =~ ^[[:space:]]*[0-9]+$ ]] || return 1
    rss=$((rss + r))
  done
  printf '%.0f,%d' "$fp" "$((rss / 1024))"
}
# CPU seconds (user+sys) summed over the PIDs given
cpus() {
  local p
  for p in "$@"; do ps -o time= -p "$p" 2>/dev/null || return 1; done |
    awk -F: -v count="$#" '{
      if ($0 !~ /^[[:space:]]*([0-9]+:)+[0-9]+([.][0-9]+)?$/) exit 1
      s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; t += s
    } END { if (!count || NR != count) exit 1; printf "%.2f\n", t }'
}
disk() {
  local d
  for d in "${dirs[@]}"; do
    # A competitor's cache may first appear during create.
    if [[ $tool == vk8s* || -e $d ]]; then du -Hsk "$d" || return 1; fi
  done | awk '{s+=$1} END {printf "%.3f\n", s / 1024}'
}
measure() {
  local min=$1 p c0 c1 m
  p=$(procs) && [[ -n $p ]] || return 1
  c0=$(cpus $p) || return 1
  sleep $((min * 60)) || return 1
  c1=$(cpus $p) && m=$(mem $p) || return 1
  [[ $(procs) == "$p" ]] || return 1
  awk -v m="$m" -v start="$c0" -v end="$c1" -v min="$min" 'BEGIN {
    if (end < start || min <= 0) exit 1
    printf "%s,%.4f\n", m, (end - start) * 100 / (min * 60)
  }'
}

wait_for() {
  local deadline=$((SECONDS + 300)) output
  while (( SECONDS < deadline )); do
    if output=$(k "${@:3}" 2>/dev/null) && [[ $output =~ $1 ]]; then return 0; fi
    sleep "$2"
  done
  say "timed out waiting for ${*:3}"
  exit 1
}

reset
# before a run, no process of the tool runs (kiac: no VM; the daemons stay)
if [ "$tool" = kiac-k3s ]; then busy=$(vms); else busy=$(procs | wc -l | tr -d ' '); fi
if [ "$busy" != 0 ]; then say "processes of $tool already run: $(procs | tr '\n' ' ')"; exit 1; fi
disk0=$(disk) || exit 1
if [[ $tool == vk8s* ]]; then
  deleted=no
  trap cleanup EXIT
  trap 'exit 1' INT TERM HUP
fi
say "create ($tool, cpus ${CPUS:-default}, memory ${MEM_MIB:-default})"
t0=$(now)
create >&2 || {
  # keep what explains it (lima's logs go with the instance), then leave
  # nothing behind that would block the next tool
  f=out/bench/fail-$tool-$(date +%H%M%S); mkdir -p "$f"
  [[ $tool == lima-* ]] && cp "$HOME/.lima/$name"/*.log "$f"/ 2>/dev/null
  say "create failed (logs in $f)"; reset; exit 1
}
if [[ $tool != vk8s* ]]; then
  trap 'delete >&2' EXIT
  trap 'exit 1' INT TERM HUP
fi
wait_for '^[^[:space:]]+[[:space:]]+Ready([[:space:]]|$)' 1 get nodes --no-headers
t1=$(now)
wait_for '^1$' 1 -n kube-system get deploy coredns -o jsonpath='{.status.availableReplicas}'
t2=$(now)
say "node Ready $(secs $t0 $t1) s, CoreDNS $(secs $t0 $t2) s; settle $settle min"
ver=$(k version -o json 2>/dev/null | jq -er .serverVersion.gitVersion) || exit 1
sleep $((settle * 60))
idle=$(measure "$window") || { say "incomplete idle sample"; exit 1; }
disk1=$(disk) || exit 1
say "idle: $idle (footprint MiB, RSS MiB, CPU %); first pod"
t3=$(now)
k create deployment web --image="$nginx" >/dev/null || exit 1
wait_for '^1$' 0.5 get deploy web -o jsonpath='{.status.availableReplicas}'
t4=$(now)
disk3=$(disk) || exit 1
# where the first start went: the kubelet's own account of the pull, and
# the pod's timestamps
say "first pod: $(k get events --field-selector reason=Pulled -o jsonpath='{.items[*].message}' 2>/dev/null)"
say "first pod: $(k get pods -l app=web -o jsonpath='{range .items[*]}created {.metadata.creationTimestamp}{range .status.conditions[*]} {.type} {.lastTransitionTime}{end}{end}' 2>/dev/null)"
# the same image again, on the node that holds it: five times, timed by a
# watch (a 0.5 s poll cannot tell 0.6 s from 1 s), the median reported.
# The kubelet's own wait before the sandbox varies by 0.3 s steps.
agains=
for _ in 1 2 3 4 5; do
  k delete deployment web --wait=true >/dev/null || exit 1
  wait_for '^$' 0.3 get pods -l app=web --no-headers
  t7=$(now)
  k create deployment web --image="$nginx" >/dev/null || exit 1
  k rollout status deploy/web --timeout=120s >/dev/null || exit 1
  t8=$(now)
  agains="$agains $(secs $t7 $t8)"
done
again=$(printf '%s\n' $agains | sort -n | sed -n 3p)
say "nginx Available $(secs $t3 $t4) s, again$agains s (median $again)"
sleep 60
pod=$(mem $(procs)) || exit 1
t5=$(now)
delete >&2 || exit 1
deleted=yes
if [[ $tool != vk8s* ]]; then trap - EXIT INT TERM HUP; fi
t6=$(now)
sleep 10
left=$(procs | wc -l | tr -d ' '); disk2=$(disk) || exit 1
echo "tool,cpus,mem_mib,server,ready_s,dns_s,idle_fp_mib,idle_rss_mib,idle_cpu_pct,disk_before_mib,disk_idle_mib,nginx_s,nginx_again_s,disk_pod_mib,pod_fp_mib,pod_rss_mib,delete_s,left_procs,disk_after_mib"
echo "$tool,${CPUS:-default},${MEM_MIB:-default},$ver,$(secs $t0 $t1),$(secs $t0 $t2),$idle,$disk0,$disk1,$(secs $t3 $t4),$again,$disk3,$pod,$(secs $t5 $t6),$left,$disk2"
