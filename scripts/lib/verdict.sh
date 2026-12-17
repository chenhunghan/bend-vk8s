#!/usr/bin/env bash
# Bend 2.0.40 expands large Nat literals into nested constructors when
# preparing input for BendTT. Plan.cert_check_ms alone can exhaust the
# default JavaScriptCore stack in proofs/local_network.bend.
set -eu
stack=$(ulimit -S -s)
if [[ $stack != unlimited && $stack -lt 32768 ]]; then
  ulimit -S -s 32768
fi
export BUN_JSC_maxPerThreadStackUsage=${BUN_JSC_maxPerThreadStackUsage:-16777216}
exec bend "$1" --verdict
