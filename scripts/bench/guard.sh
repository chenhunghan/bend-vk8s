#!/usr/bin/env bash
# macOS: keeps a long test run (bench, certified run, soak) from wearing the
# Mac down. The Mac this runs on has an endpoint security agent that
# records every file event; on 2026-11-19 a run that churned files hung it
# twice (docs/STATUS.md, docs/ref/layers-sqfs.md).
#   scripts/bench/guard.sh check          exit 1 when the Mac is short of room
#   scripts/bench/guard.sh watch PID      every 30 s; after 3 bad checks in a
#                                         row, stop PID (and its children) and
#                                         delete the clusters PID created
# What watch may delete: only clusters that were not there when it started,
# and only in an isolated home (one with ~/.vk8s/ports, which
# scripts/isolated.sh's non-default ports write). In any other home, such
# as an installed vk8s's, it stops PID and deletes nothing: on 2026-12-09 a
# guard started beside scripts/isolated.sh, under the real HOME, deleted
# every cluster of an installed vk8s someone else was using. Run it inside
# the isolation: scripts/isolated.sh scripts/bench/guard.sh watch PID.
# If listing the clusters fails at the start, it deletes nothing.
# Short of room: free disk under 15 GiB, system-wide memory free under 20%,
# a 1-minute load average over twice the CPU count (GUARD_LOAD), or a host name lookup (dscacheutil,
# through mDNSResponder) that takes more than 5 s or fails: on 2026-11-19
# the Mac hung twice after mDNSResponder froze during a long run. Each
# check's lookup time goes to out/dns-probe.log. The agent's own CPU is not visible
# without root, so load and memory stand for it.
set -uo pipefail
cd "$(dirname "$0")/../.."
v=${VK8S_BIN:-out/vk8s}
ncpu=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 8)
min_disk=${GUARD_DISK_GIB:-15} min_free=${GUARD_FREE_PCT:-20} max_load=${GUARD_LOAD:-$((2 * ncpu))}
interval=${GUARD_INTERVAL:-30}
home=${HOME:?HOME is not set}

# the names of this home's clusters, one per line; fails when list fails
names() {
  local j; j=$("$v" list --output json 2>/dev/null) || return 1
  printf '%s' "$j" | python3 -c 'import sys,json
for c in json.load(sys.stdin): print(c.get("Name") or c.get("name"))'
}

# ms one lookup of example.com takes through the host resolver, or 9999
# when it fails or passes 5 s.
dns_ms() {
  local t0 t1
  t0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  if perl -e 'alarm 5; exec @ARGV' dscacheutil -q host -a name example.com 2>/dev/null | grep -q '^ip_address'; then
    t1=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000'); echo $((t1 - t0))
  else
    echo 9999
  fi
}

state() {
  local disk free load dns
  disk=$(df -g / | awk 'NR==2 {print $4}')
  free=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ {gsub("%","",$2); print $2}')
  load=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  dns=$(dns_ms)
  mkdir -p out; echo "$(date '+%F %T') dns_ms=$dns load=$load free=${free:-?}" >> out/dns-probe.log
  echo "disk=${disk}GiB free=${free:-?}% load=$load dns=${dns}ms"
  [ "${disk:-0}" -ge "$min_disk" ] && [ "${free:-100}" -ge "$min_free" ] && [ "$load" -le "$max_load" ] && [ "$dns" -le 5000 ]
}

# stop PID; then delete the clusters in this home that are not in KEEP (the
# file of names taken when watch started), only in an isolated home
stop() {
  local pid=$1 keep=$2 c
  pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null
  sleep 5
  if [ ! -f "$home/.vk8s/ports" ]; then
    echo "guard: $home has no .vk8s/ports (not an isolated home): deleting no cluster" >&2; return
  fi
  if [ ! -f "$keep" ]; then
    echo "guard: no list of the clusters from the start: deleting no cluster" >&2; return
  fi
  names | while read -r c; do
    [ -n "$c" ] || continue
    if grep -qxF -- "$c" "$keep"; then echo "guard: keeping $c (there before the run)" >&2; continue; fi
    echo "guard: deleting $c (created during the run)" >&2; "$v" delete "$c" >/dev/null 2>&1
  done
}

case ${1:-} in
  check)
    s=$(state); ok=$?; echo "guard: $s"; exit $ok ;;
  watch)
    pid=${2:?pid}; bad=0
    keep=$(mktemp "${TMPDIR:-/tmp}/guard-keep.XXXXXX")
    trap 'rm -f "$keep"' EXIT
    if names > "$keep"; then
      echo "guard: watching $pid in $home; $(grep -c . "$keep") clusters there now are never deleted" >&2
    else
      rm -f "$keep"; echo "guard: watching $pid in $home; cannot list the clusters, so it will delete none" >&2
    fi
    while kill -0 "$pid" 2>/dev/null; do
      if s=$(state); then bad=0; else bad=$((bad + 1)); echo "guard: short of room ($s), $bad of 3" >&2; fi
      if [ "$bad" -ge 3 ]; then echo "guard: stopping $pid ($s)" >&2; stop "$pid" "$keep"; exit 1; fi
      sleep "$interval"
    done ;;
  *)
    echo "usage: guard.sh check | watch PID" >&2; exit 2 ;;
esac
