#!/usr/bin/env bash
# Exercise the exact Kine and etcdctl commands used for open snapshots.
set -euo pipefail
archive=${1:?usage: tests/kine_ctl.sh KINE_SOURCE.tgz}
archive=$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")
cd "$(dirname "$0")/.."
work=$(mktemp -d /tmp/vk8s-ctl.XXXXXXXX)
pid=
cleanup() {
  if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
bend host/multicall.bend -o "$work/builder"
"$work/builder" kine-ctl-source "$archive" "$work/src"
"$work/builder" kine-source "$archive" "$work/standalone"
src=("$work"/src/kine-*)
old=("$work"/standalone/kine-*)
export GOWORK=off CGO_ENABLED=1
go -C "${old[0]}" build -p 1 -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$work/previous" .
CGO_CFLAGS="$(cat "$work/src/cflags")" go -C "${src[0]}" build -p 1 -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$work/kine" .
ln -s kine "$work/etcdctl"
"$work/etcdctl" version | grep -Fx 'etcdctl version: 3.6.16'
"$work/kine" --version | grep '^kine version '
sock=unix://$work/kine.sock
c() { "$work/etcdctl" --endpoints "$sock" "$@"; }
start() {
  "$work/$1" --listen-address="$sock" --metrics-bind-address=0 \
    --endpoint="sqlite://$work/$2.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate" >"$work/log" 2>&1 &
  pid=$!
  for _ in {1..100}; do
    kill -0 "$pid" || { cat "$work/log"; exit 1; }
    if [ -S "$work/kine.sock" ]; then return; fi
    sleep .1
  done
  cat "$work/log"
  exit 1
}
stop() {
  kill "$pid"
  wait "$pid" || true
  pid=
  rm -f "$work/kine.sock"
}
start previous before
key=/registry/test/one
put() {
  printf 'mod("%s") = "0"\n\nput %s %s\n\n\n' "$key" "$key" "$1" | c txn -w json
}
put '"data\x00\xff\n"' | grep -q '"succeeded":true'
stop
start kine before
c get / --prefix --count-only -w fields > "$work/fields"
grep -q '^"Revision" : [0-9]' "$work/fields"
c get / 0 --limit 1000 -w json > "$work/page"
rev=$(sed -n 's/.*"revision":\([0-9]*\).*/\1/p' "$work/page")
c get "$key" 0 --limit 1000 --rev "$rev" -w json > "$work/next"
value=$(python3 - "$work/page" "$work/next" <<'PY'
import base64, json, sys
for path in sys.argv[1:]:
    with open(path) as f:
        kv = {base64.b64decode(x["key"]):base64.b64decode(x["value"]) for x in json.load(f)["kvs"]}
    data = kv[b"/registry/test/one"]
    assert data == b"data\x00\xff\n"
print('"' + ''.join('\\x%02x' % byte for byte in data) + '"')
PY
)
stop
start kine after
put "$value" > "$work/put"
grep -q '"succeeded":true' "$work/put"
rev=$(sed -n 's/.*"revision":\([0-9]*\).*/\1/p' "$work/put")
c compaction "$rev"
stop
start previous after
c get "$key" --print-value-only > "$work/value"
printf 'data\000\377\n\n' | cmp - "$work/value"
echo 'PASS Kine upgrade, binary snapshot round trip and rollback'
