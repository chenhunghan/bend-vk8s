#!/usr/bin/env bash
# Bend 2.0.40 can exhaust JavaScriptCore's default stack while emitting
# the guest program or expanding large Nat literals for the proof kernel.
set -eu
stack=$(ulimit -S -s)
if [[ $stack != unlimited && $stack -lt 32768 ]]; then
  ulimit -S -s 32768
fi
export BUN_JSC_maxPerThreadStackUsage=${BUN_JSC_maxPerThreadStackUsage:-16777216}
exec bend "$@"
