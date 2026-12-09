#!/usr/bin/env bash
# scripts/bench/guard.sh watch deletes only what the watched run created,
# and only in an isolated home. On 2026-12-09 a guard that ran under the
# real HOME deleted every cluster of an installed vk8s in use.
# Uses a stub vk8s (list, delete) and GUARD_LOAD=-1, so every check is bad
# and the guard trips after 3 checks; no VM runs. Prints PASS/FAIL lines.
set -uo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
t=$(mktemp -d "${TMPDIR:-/tmp}/guard-test.XXXXXX")
trap 'rm -rf "$t"' EXIT
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

# stub vk8s: clusters are files in $HOME/.vk8s/clusters
cat > "$t/vk8s" <<'EOF'
#!/usr/bin/env bash
d=$HOME/.vk8s/clusters
case $1 in
  list)
    [ -e "$HOME/list-fails" ] && exit 1
    printf '['; sep=
    for f in "$d"/*; do [ -e "$f" ] || continue; printf '%s{"Name": "%s"}' "$sep" "$(basename "$f")"; sep=,; done
    printf ']\n' ;;
  delete) rm -f "$d/$2"; echo "$2" >> "$HOME/deleted" ;;
esac
EOF
chmod +x "$t/vk8s"

# run CASE: a home with clusters a b, an optional ports file, a watched
# sleep that creates cluster c once the guard has listed; the guard trips
run_case() {
  local name=$1 ports=$2 listfails=$3 h=$t/$1 pid gpid
  mkdir -p "$h/.vk8s/clusters"; touch "$h/.vk8s/clusters/a" "$h/.vk8s/clusters/b" "$h/deleted"
  [ "$ports" = yes ] && echo "VK8S_CACHE_PORT=32100" > "$h/.vk8s/ports"
  [ "$listfails" = yes ] && touch "$h/list-fails"
  sleep 300 & pid=$!; disown "$pid"
  HOME=$h VK8S_BIN=$t/vk8s GUARD_LOAD=-1 GUARD_INTERVAL=1 \
    "$repo/scripts/bench/guard.sh" watch "$pid" 2> "$h/guard.log" & gpid=$!
  for _ in $(seq 50); do grep -q 'watching' "$h/guard.log" 2>/dev/null && break; sleep 0.2; done
  rm -f "$h/list-fails"
  touch "$h/.vk8s/clusters/c"
  wait "$gpid"
  if kill -0 "$pid" 2>/dev/null; then fail "$name: the watched process is stopped"; kill "$pid"; else pass "$name: the watched process is stopped"; fi
  wait "$pid" 2>/dev/null
}

# 1. the real-home case: no ports file
run_case real no no
[ ! -s "$t/real/deleted" ] && pass "home without .vk8s/ports: no cluster deleted" || fail "home without .vk8s/ports: deleted $(tr '\n' ' ' < "$t/real/deleted")"
ls "$t/real/.vk8s/clusters" | tr '\n' ' ' | grep -qx 'a b c ' && pass "home without .vk8s/ports: a b c remain" || fail "home without .vk8s/ports: clusters left: $(ls "$t/real/.vk8s/clusters")"
grep -q 'not an isolated home' "$t/real/guard.log" && pass "home without .vk8s/ports: it says why" || fail "home without .vk8s/ports: no reason in the log"

# 2. an isolated home: only c, created during the run, goes
run_case iso yes no
[ "$(cat "$t/iso/deleted")" = c ] && pass "isolated home: only c (created during the run) deleted" || fail "isolated home: deleted $(tr '\n' ' ' < "$t/iso/deleted")"
[ -e "$t/iso/.vk8s/clusters/a" ] && [ -e "$t/iso/.vk8s/clusters/b" ] && pass "isolated home: a and b (there before) remain" || fail "isolated home: a or b deleted"

# 3. an isolated home where the first list fails: nothing goes
run_case nolist yes yes
[ ! -s "$t/nolist/deleted" ] && pass "first list fails: no cluster deleted" || fail "first list fails: deleted $(tr '\n' ' ' < "$t/nolist/deleted")"

echo "guard: $fails failed"
[ "$fails" -eq 0 ]
