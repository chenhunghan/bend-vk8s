#!/usr/bin/env bash
# No hypervisor or installed cluster. Our own PID stands in for a live VM.
set -euo pipefail
guard=$(cd "$(dirname "$0")/.." && pwd)/scripts/lib/regression-guard.py
tmp=$(mktemp -d)
trap 'cd / && rm -r "$tmp"' EXIT
cd "$tmp"
mkdir -p out "home one/hc/nodes/worker-1"
first="$PWD/home one/hc"
second="$PWD/home two/hc"
attempt() ( exec 9>>out/regression.lock; python3 "$guard" "$@" )
reject() {
  if "$@" 2>error; then echo "unexpected success" >&2; exit 1; fi
}
(
  exec 9>>out/regression.lock
  python3 "$guard" "$first"
  {
    reject attempt "$second"
    grep -q 'another isolated regression' error
  } 9>&-
)
echo $$ > "$first/nodes/worker-1/vmm.pid"
reject attempt "$second"
grep -q 'worker-1/vmm.pid' error
attempt "$first"
reject python3 "$guard" --after-delete "$first"
grep -q 'worker-1/vmm.pid' error
mv "$first/nodes/worker-1/vmm.pid" "$first/vmm.pid"
reject attempt "$second"
grep -q 'hc/vmm.pid' error
echo 2147483647 > "$first/vmm.pid"
python3 "$guard" --after-delete "$first"
attempt "$second"
echo 'PASS isolated regression lock, worker and server retries, stale PID'
