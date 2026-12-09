#!/usr/bin/env bash
# Two vk8s instances on one host, and the one never touches the other
# (docs/ref/isolated-instances.md, "The e2e test": checks 1-10).
#
# A is either the real home (ISO_A=real: the test only reads it; its
# clusters keep running) or, with ISO_A unset, a second temporary home on
# the default ports that the test creates (CI, where nothing is installed).
# B is a home on non-default ports: $HOME when run through
# scripts/isolated.sh (VK8S_ISOLATED_FROM is the real home, and A with
# ISO_A=real), else a temporary home on 32100/32110/32200. Both name their
# cluster `iso`, so a name clash would show.
#
# usage: tests/isolation.sh
#   scripts/isolated.sh tests/isolation.sh            (beside an installed vk8s: ISO_A=real)
#   VK8S_BIN=out/vk8s VK8S_ASSETS=... tests/isolation.sh   (CI: A temporary)
# Environment: VK8S_BIN (else VK8S, else out/vk8s), VK8S_ASSETS (passed
# through), KUBECTL (else kubectl), ISO_A (real, or empty for a
# temporary A; unset means real under scripts/isolated.sh), ISO_IMAGE (the
# image of check 3; it must be in neither home's store, default
# docker.io/library/alpine:3.20), VK8S_NODE_HOST=vm (check 10 on Linux;
# macOS always runs it). Needs nc, curl, and lsof or ss.
# Prints PASS/FAIL lines; exits 1 on any FAIL. It fails closed when it
# cannot list A's home or reach A's clusters.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
repo=$PWD

fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
t() { local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }
note() { echo "-- $*"; }
until_ok() { local end=$(( $(date +%s) + $1 )); shift; until "$@"; do [ "$(date +%s)" -lt "$end" ] || return 1; sleep 2; done; }
tmo() { # tmo SECONDS CMD...: coreutils timeout when there is one (macOS may lack it)
  local s=$1; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$s" "$@"
  else "$@"; fi
}

vk8s=${VK8S_BIN:-${VK8S:-out/vk8s}}
case $vk8s in /*) ;; *) vk8s=$repo/$vk8s ;; esac
[ -x "$vk8s" ] || { echo "FAIL no vk8s binary at $vk8s (set VK8S_BIN)"; exit 1; }
kubectl=${KUBECTL:-kubectl}
command -v "$kubectl" >/dev/null 2>&1 || { echo "FAIL no kubectl ($kubectl)"; exit 1; }
probe_image=docker.io/library/busybox:1.36
work=$(mktemp -d "${TMPDIR:-/tmp}/vk8s-iso.XXXXXX")
nodehost_path=false
{ [ "$(uname)" = Darwin ] || [ "${VK8S_NODE_HOST:-}" = vm ]; } && nodehost_path=true

# --- the two homes
if [ -n "${VK8S_ISOLATED_FROM:-}" ]; then
  B=$HOME b_temp=false
  bc=${VK8S_CACHE_PORT:?} bl=${VK8S_LAYERS_PORT:?} bn=${VK8S_NODEHOST_PORT:?}
else
  B=$work/b b_temp=true
  bc=${VK8S_CACHE_PORT:-32100} bl=${VK8S_LAYERS_PORT:-32110} bn=${VK8S_NODEHOST_PORT:-32200}
fi
# The pulled image: ISO_IMAGE, else the first of a few small images B's
# filler has never asked for (B's home outlives a run under
# scripts/isolated.sh, so a second run needs another image).
# repo_path is the repository path, as the filler's log names it (REGISTRY/PATH@DIGEST).
rpath() { local p=${1#*/}; echo "${p%%[:@]*}"; }
image=${ISO_IMAGE:-}
if [ -z "$image" ]; then
  for i in docker.io/library/alpine:3.20 docker.io/library/memcached:1.6-alpine docker.io/library/redis:7-alpine \
    docker.io/library/nginx:1.27-alpine docker.io/library/httpd:2.4-alpine docker.io/library/caddy:2-alpine; do
    grep -qs -- "$(rpath "$i")" "$B/.vk8s/layers-serve.log" || { image=$i; break; }
  done
  image=${image:-docker.io/library/alpine:3.20}
fi
repo_path=$(rpath "$image")
# through scripts/isolated.sh, A is the real home unless ISO_A says otherwise
iso_a=${ISO_A-}
[ -z "${ISO_A+set}" ] && [ -n "${VK8S_ISOLATED_FROM:-}" ] && iso_a=real
if [ "$iso_a" = real ]; then
  A=${VK8S_ISOLATED_FROM:-$HOME} a_temp=false
else
  A=$work/a a_temp=true
fi
mkdir -p "$B/.vk8s" "$B/.kube"
echo "== A: $A ($($a_temp && echo "temporary, default ports" || echo "the real home, read only"))"
echo "== B: $B (ports $bc/$bl/$bn)"
[ "$A" != "$B" ] || { echo "FAIL A and B are one home ($A)"; exit 1; }

# VB CMD...: vk8s in B; VA CMD...: vk8s in a temporary A (never the real one)
VB() { tmo 2400 env HOME="$B" KUBECONFIG="$B/.kube/config" VK8S_CACHE_PORT="$bc" VK8S_LAYERS_PORT="$bl" VK8S_NODEHOST_PORT="$bn" "$vk8s" "$@"; }
VA() {
  $a_temp || { echo "isolation: refusing to run vk8s $* in the real home"; return 1; }
  tmo 2400 env -u VK8S_CACHE_PORT -u VK8S_LAYERS_PORT -u VK8S_NODEHOST_PORT HOME="$A" KUBECONFIG="$A/.kube/config" "$vk8s" "$@"
}
# k HOME CLUSTER ARGS...: kubectl on a cluster of a home (its own cache dir)
k() { local h=$1 c=$2; shift 2; "$kubectl" --kubeconfig "$h/.vk8s/clusters/$c/kubeconfig.yaml" --cache-dir "$work/kcache" --request-timeout=30s "$@"; }
listens() { nc -z -w 2 127.0.0.1 "$1" >/dev/null 2>&1; }
closed() { ! listens "$1"; }
# listener_pids PORT: the pids that listen on 127.0.0.1:PORT
listener_pids() {
  if command -v lsof >/dev/null 2>&1; then lsof -nP -t -iTCP:"$1" -sTCP:LISTEN 2>/dev/null
  else ss -ltnpH "sport = :$1" 2>/dev/null | grep -o 'pid=[0-9]*' | cut -d= -f2; fi | sort -u
}
# stop_listener PORT WHAT: end the processes on PORT whose command line names WHAT
stop_listener() {
  local p
  for p in $(listener_pids "$1"); do
    ps -o command= -p "$p" 2>/dev/null | grep -q -- "$2" && kill "$p" 2>/dev/null
  done
  until_ok 30 closed "$1"
}
held_by() { [ -n "$2" ] && listener_pids "$1" | grep -qx "$2"; }
b_cache_closed() { closed "$bc" && closed $(( bc + 1 )) && closed $(( bc + 2 )) && closed $(( bc + 3 )); }
lines() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }

# listing HOME: path, size and mtime of every file under HOME/.vk8s, sorted
listing() {
  [ -d "$1/.vk8s" ] || return 1
  if [ "$(uname)" = Darwin ]; then
    (cd "$1/.vk8s" && find . ! -type d -exec stat -f '%N	%z	%m' {} +) | LC_ALL=C sort
  else
    (cd "$1/.vk8s" && find . ! -type d -printf '%p\t%s\t%T@\n') | LC_ALL=C sort
  fi
}
# pids HOME: the live VMM pids under HOME/.vk8s, with their files
pids() {
  local f p
  find "$1/.vk8s/clusters" "$1/.vk8s/nodehost" -maxdepth 4 -name vmm.pid 2>/dev/null | LC_ALL=C sort | while read -r f; do
    p=$(cat "$f" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "${f#"$1"/.vk8s/} $p"
  done
}
clusters_of() { for f in "$1"/.vk8s/clusters/*/kubeconfig.yaml; do [ -f "$f" ] && basename "$(dirname "$f")"; done; }
answers() { k "$A" "$1" get nodes >/dev/null 2>&1; }
# all_answer: every cluster of A that answered before still answers
all_answer() {
  local c ok=0
  for c in $a_up; do answers "$c" || { echo "   A's $c does not answer"; ok=1; }; done
  return $ok
}
a_cache_up() { [ "$(curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:15002/v2/)" != 000 ]; }

b_clean() {
  VB delete isonh >/dev/null 2>&1; VB delete iso >/dev/null 2>&1
  VB cache stop >/dev/null 2>&1
  stop_listener "$bl" "layers serve" >/dev/null 2>&1
}
diag() {
  local f
  echo "--- diagnostics"
  for f in "$B"/.vk8s/cache/serve.log "$B"/.vk8s/layers-serve.log "$B"/.vk8s/clusters/*/console.log "$B"/.vk8s/clusters/*/nodes/*/console.log \
    "$B"/.vk8s/nodehost/console.log; do
    [ -f "$f" ] && { echo "--- $f"; tail -n 40 "$f"; }
  done
  if $a_temp; then
    for f in "$A"/.vk8s/cache/serve.log "$A"/.vk8s/layers-serve.log "$A"/.vk8s/clusters/*/console.log; do
      [ -f "$f" ] && { echo "--- $f"; tail -n 40 "$f"; }
    done
  fi
}
cleanup() {
  [ "$fails" = 0 ] || diag
  b_clean
  if $a_temp; then
    VA delete iso >/dev/null 2>&1; VA cache stop >/dev/null 2>&1
    stop_listener 32000 "layers serve" >/dev/null 2>&1
  fi
  $b_temp && rm -rf "$B"
  $a_temp && rm -rf "$A"
  rm -rf "$work"
}
trap cleanup EXIT

echo "== 1. settings out of range, or blocks that overlap, are refused"
for bad in "VK8S_CACHE_PORT=40000" "VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32102" "VK8S_NODEHOST_PORT=32760"; do
  s=$work/scratch; rm -rf "$s"; mkdir -p "$s"
  # shellcheck disable=SC2086 # $bad is the settings, one word each
  out=$(tmo 120 env -u VK8S_CACHE_PORT -u VK8S_LAYERS_PORT -u VK8S_NODEHOST_PORT HOME="$s" KUBECONFIG="$s/.kube/config" $bad "$vk8s" create iso --connect=false 2>&1)
  rc=$?
  echo "   $bad: $(head -1 <<<"$out")"
  t "$bad: vk8s create fails" test "$rc" != 0
  t "$bad: the message names 32001..32767" grep -q '32001\.\.32767' <<<"$out"
  t "$bad: it creates nothing" test -z "$(find "$s" -mindepth 1 2>/dev/null)"
done

echo "== A before B"
if $a_temp; then
  busy=
  for p in 15001 15002 15003 15004 32000; do listens "$p" && busy="$busy $p"; done
  if [ -n "$busy" ]; then
    fail "the default ports are free for a temporary A (busy:$busy; stop that instance's cache and filler, or set ISO_A=real)"
    echo "$fails FAIL"; exit 1
  fi
  if VA create iso --backend vm --connect=false; then pass "A creates iso on the default ports"
  else fail "A creates iso on the default ports"; echo "$fails FAIL"; exit 1; fi
  t "A's nodes are Ready" k "$A" iso wait --for=condition=Ready node --all --timeout=900s
  t "A's CoreDNS is available" k "$A" iso -n kube-system wait --for=condition=available deploy/coredns --timeout=900s
  # past the filler's first gc round (60 s after it starts), so its log
  # stays still unless something asks
  sleep 75
fi
[ -d "$A/.vk8s" ] || { fail "A's home $A/.vk8s cannot be listed"; echo "$fails FAIL"; exit 1; }
if ! listing "$A" > "$work/a-before.txt"; then fail "A's home could be listed (before)"; echo "$fails FAIL"; exit 1; fi
note "A: $(wc -l < "$work/a-before.txt" | tr -d ' ') files"
a_clusters=$(clusters_of "$A")
a_up=
for c in $a_clusters; do if answers "$c"; then a_up="$a_up $c"; else note "A's $c does not answer (stopped or paused); not watched"; fi; done
a_up=${a_up# }
note "A's clusters that answer: ${a_up:-none}"
if [ -z "$a_up" ]; then fail "A has a running cluster to watch"; echo "$fails FAIL"; exit 1; fi
$a_temp && t "A's iso answers" answers iso
pids "$A" > "$work/a-pids-before.txt"
note "A's VMMs: $(tr '\n' ' ' < "$work/a-pids-before.txt")"
a_cache_log=$A/.vk8s/cache/serve.log a_fill_log=$A/.vk8s/layers-serve.log
a_cache_n=$(lines "$a_cache_log") a_fill_n=$(lines "$a_fill_log")
a_cache_was=false; a_cache_up && a_cache_was=true
a_fill_was=false; listens 32000 && a_fill_was=true
$a_temp && { t "A's cache answers on 15002" $a_cache_was; t "A's filler listens on 32000" $a_fill_was; }
b_cache_log=$B/.vk8s/cache/serve.log b_fill_log=$B/.vk8s/layers-serve.log
named() { grep -qs -- "$repo_path" "$@"; }
# B must not have the image yet, so its pull goes through B's filler; A may
# have pulled it before (its history is its own): A's check below reads only
# the lines A's logs gain during the test
if named "$b_fill_log"; then
  fail "$image is not in B's store yet (B's filler log names $repo_path; set ISO_IMAGE to another image)"
fi

echo "== B"
# what scripts/isolated.sh does: B never hands out an API port of A's
if $b_temp; then
  for f in "$A"/.vk8s/clusters/*/cluster.env; do [ -f "$f" ] && sed -n 's/^PORT=\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$f"; done | sort -nu > "$B/.vk8s/reserved-ports"
fi
note "reserved-ports: $(tr '\n' ' ' < "$B/.vk8s/reserved-ports" 2>/dev/null)"
VB delete iso >/dev/null 2>&1
if VB create iso --backend vm --nodes 1 --connect=false; then pass "B creates iso (a control plane and a worker)"
else fail "B creates iso"; fi
t "B's nodes are Ready" k "$B" iso wait --for=condition=Ready node --all --timeout=900s

echo "== 2. the ports file"
pf=$B/.vk8s/ports
cat "$pf" 2>/dev/null | sed 's/^/   /'
t "B/.vk8s/ports names B's ports" sh -c "grep -qx 'VK8S_CACHE_PORT=$bc' '$pf' && grep -qx 'VK8S_LAYERS_PORT=$bl' '$pf' && grep -qx 'VK8S_NODEHOST_PORT=$bn' '$pf'"
other=$(( bc + 20 ))
out=$(tmo 120 env HOME="$B" KUBECONFIG="$B/.kube/config" VK8S_CACHE_PORT="$other" VK8S_LAYERS_PORT="$bl" VK8S_NODEHOST_PORT="$bn" "$vk8s" list 2>&1); rc=$?
echo "   VK8S_CACHE_PORT=$other: $(head -1 <<<"$out")"
t "a command in B with another cache port fails" test "$rc" != 0
t "its message names the home's ports" grep -q "this home uses ports" <<<"$out"
t "A has no ports file" test ! -e "$A/.vk8s/ports"

echo "== 7. B's API port is none of the reserved ones"
bport=$(sed -n 's/^PORT=//p' "$B/.vk8s/clusters/iso/cluster.env" 2>/dev/null | head -1)
note "B's iso PORT=$bport"
t "B's cluster.env PORT=$bport is in none of reserved-ports" sh -c "[ -n '$bport' ] && ! grep -qx '$bport' '$B/.vk8s/reserved-ports'"

echo "== 3. a pod in B, its image in neither store"
b_cache_n=$(lines "$b_cache_log") b_fill_n=$(lines "$b_fill_log")
k "$B" iso run iso-pod --image="$image" --restart=Never --command -- sleep 3600 >/dev/null
t "B's pod with $image runs" k "$B" iso wait --for=jsonpath='{.status.phase}'=Running pod/iso-pod --timeout=600s

echo "== 6. A's clusters answer during B's run, with the same VMMs"
t "A's clusters answer (during)" all_answer
pids "$A" > "$work/a-pids-during.txt"
t "A's VMM pids are unchanged (during)" cmp -s "$work/a-pids-before.txt" "$work/a-pids-during.txt"

echo "== 4. the pull went through B's cache and filler, not A's"
sleep 5
b_cache_d=$(( $(lines "$b_cache_log") - b_cache_n )) b_fill_d=$(( $(lines "$b_fill_log") - b_fill_n ))
note "B: cache log +$b_cache_d lines, filler log +$b_fill_d lines"
t "B's filler log names $repo_path (its layer asks)" named "$b_fill_log"
t "B's cache log gained lines with the pull" test "$b_cache_d" -gt 0
a_cache_d=$(( $(lines "$a_cache_log") - a_cache_n )) a_fill_d=$(( $(lines "$a_fill_log") - a_fill_n ))
t "A's cache log gained no line (+$a_cache_d)" test "$a_cache_d" = 0
t "A's filler log gained no line (+$a_fill_d)" test "$a_fill_d" = 0
# only the lines A's logs gained since the test began
a_new() { [ -f "$1" ] && tail -n +"$(( $2 + 1 ))" "$1"; }
a_gained_none() { ! { a_new "$a_cache_log" "$a_cache_n"; a_new "$a_fill_log" "$a_fill_n"; } | grep -q -- "$repo_path"; }
t "no line A's logs gained names $repo_path" a_gained_none
[ "$a_cache_d" = 0 ] || tail -n "$a_cache_d" "$a_cache_log" | sed 's/^/   A cache: /'
[ "$a_fill_d" = 0 ] || tail -n "$a_fill_d" "$a_fill_log" | sed 's/^/   A filler: /'

echo "== 8. B's guest saw its ports"
node=$(k "$B" iso get nodes -o 'jsonpath={.items[0].metadata.name}' 2>/dev/null)
k "$B" iso run iso-probe --image="$probe_image" --restart=Never \
  --overrides="{\"apiVersion\":\"v1\",\"spec\":{\"nodeName\":\"$node\",\"hostPID\":true,\"terminationGracePeriodSeconds\":1,\"tolerations\":[{\"operator\":\"Exists\"}],\"volumes\":[{\"name\":\"root\",\"hostPath\":{\"path\":\"/\"}}],\"containers\":[{\"name\":\"probe\",\"image\":\"$probe_image\",\"command\":[\"sleep\",\"3600\"],\"securityContext\":{\"privileged\":true},\"volumeMounts\":[{\"name\":\"root\",\"mountPath\":\"/host\"}]}]}}" >/dev/null
if k "$B" iso wait --for=condition=Ready pod/iso-probe --timeout=600s >/dev/null; then
  hosts=$(k "$B" iso exec iso-probe -- cat /host/etc/containerd/certs.d/docker.io/hosts.toml 2>&1)
  # shellcheck disable=SC2016 # the probe's shell expands it
  senv=$(k "$B" iso exec iso-probe -- sh -c 'for p in /proc/[0-9]*; do tr "\0" " " < $p/cmdline 2>/dev/null | grep -q "vk8s-guest snapshotter " && tr "\0" "\n" < $p/environ; done' 2>&1)
else
  hosts='' senv=''; k "$B" iso describe pod iso-probe 2>&1 | tail -n 20
fi
sed 's/^/   hosts.toml: /' <<<"$hosts"
t "B's node's docker.io hosts.toml names 10.0.2.2:$bc" grep -q "10\.0\.2\.2:$bc" <<<"$hosts"
t "the snapshotter's environment names VK8S_LAYERS_PORT=$bl" grep -qx "VK8S_LAYERS_PORT=$bl" <<<"$senv"

if $nodehost_path; then
  echo "== 10. the node host on B's ports"
  nh=$B/.vk8s/nodehost
  VB delete isonh >/dev/null 2>&1
  t "B creates isonh --backend container" VB create isonh --backend container --connect=false
  nhpid=$(cat "$nh/vmm.pid" 2>/dev/null)
  nport=$(sed -n 's/^PORT=//p' "$B/.vk8s/clusters/isonh/cluster.env" 2>/dev/null | head -1)
  first=$(( bn + 1 ))
  t "isonh's API is the node host's forward on $first (PORT=$nport)" test "$nport" = "$first"
  t "B's node host (pid ${nhpid:-none}) listens on $first" held_by "$first" "$nhpid"
  from_b=
  for p in $(seq 16401 16416); do
    for q in $(listener_pids "$p"); do [ "$q" = "$nhpid" ] && from_b="$from_b $p"; done
    $a_temp && listens "$p" && from_b="$from_b $p"
  done
  t "nothing listens on 16401..16416 from B${from_b:+ (busy:$from_b)}" test -z "$from_b"
  t "B deletes isonh" VB delete isonh
fi

echo "== 9. teardown in B leaves A alone"
k "$B" iso delete pod iso-pod iso-probe --wait=false >/dev/null 2>&1
t "B deletes iso" VB delete iso
t "B's cache stops" VB cache stop
t "B's cache ports $bc..$(( bc + 3 )) close" until_ok 30 b_cache_closed
t "B's filler stops" stop_listener "$bl" "layers serve"
if $a_cache_was; then t "A's cache answers on 15002 (/v2/)" a_cache_up; else note "A's cache was not running before B; not checked"; fi
if $a_fill_was; then t "A's filler port 32000 accepts a connection" listens 32000; else note "A's filler was not running before B; not checked"; fi
t "A's clusters answer (after)" all_answer
pids "$A" > "$work/a-pids-after.txt"
t "A's VMM pids are unchanged (after)" cmp -s "$work/a-pids-before.txt" "$work/a-pids-after.txt"

echo "== 5. A's home is untouched"
if listing "$A" > "$work/a-after.txt"; then
  # differences (+ added, - removed, ~ changed); allowed only for files A's
  # own processes write: logs, and the VM dirs of A's clusters and node host
  diffs=$(awk -F'\t' 'NR == FNR { b[$1] = $2 "\t" $3; next }
    { seen[$1] = 1; if (!($1 in b)) print "+ " $1; else if (b[$1] != $2 "\t" $3) print "~ " $1 }
    END { for (p in b) if (!(p in seen)) print "- " p }' "$work/a-before.txt" "$work/a-after.txt" | LC_ALL=C sort)
  allowed() {
    local p=${1#? } c
    case $p in *.log) return 0 ;; esac
    case $p in ./nodehost/*) grep -q '^\./nodehost/' "$work/a-before.txt" && return 0 ;; esac
    for c in $a_clusters; do case $p in "./clusters/$c/"*) [ "${1%% *}" != - ] && return 0 ;; esac; done
    return 1
  }
  bad=
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if allowed "$d"; then echo "   ok: $d"; else echo "   NOT A's: $d"; bad=1; fi
  done <<<"$diffs"
  t "A's listing differs only in its logs and its clusters' VM dirs" test -z "$bad"
  t "A's home has none of B's clusters (isonh)" test ! -e "$A/.vk8s/clusters/isonh"
else
  fail "A's home could be listed (after)"
fi

echo "$fails FAIL"
[ "$fails" = 0 ]
