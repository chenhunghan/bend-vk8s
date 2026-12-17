#!/usr/bin/env bash
# Verify the pinned archive with the release builder, then test its watch
# handler and SQLite driver on the build host. Pass a local tarball and optional go test flags.
set -euo pipefail
archive=${1:?usage: tests/kine_watch.sh KINE_SOURCE.tgz [go-test-flags]}
shift
archive=$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bend host/multicall.bend -o "$work/builder"
# Cover the standalone fallback and the paired release dependency graph.
for mode in kine-source kine-ctl-source; do
  echo "Testing $mode"
  "$work/builder" "$mode" "$archive" "$work/$mode"
  src=("$work/$mode"/kine-*)
  cp tests/kine/watch_test.go "${src[0]}/pkg/server/vk8s_test.go"
  cp tests/kine/sqllog_test.go "${src[0]}/pkg/logstructured/sqllog/vk8s_test.go"
  cp tests/kine/sqlite_test.go "${src[0]}/pkg/drivers/sqlite/vk8s_test.go"
  GOWORK=off CGO_ENABLED=1 CGO_CFLAGS="$(cat "$work/$mode/cflags")" \
    go -C "${src[0]}" test -p 1 -mod=readonly -run '^TestVK8S' "$@" ./pkg/server ./pkg/logstructured/sqllog ./pkg/drivers/sqlite
done
