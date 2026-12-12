#!/usr/bin/env bash
# Offline fixtures. Never invoke a real cluster CLI or signal a real PID.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/real" VK8S_BIN="$tmp/candidate" VK8S_ASSETS="$tmp/assets"
export PATH="$tmp/bin:$PATH" LOG="$tmp/commands"
mkdir "$HOME" "$tmp/bin" "$VK8S_ASSETS"
unset VK8S_ISOLATED_FROM
export SKIP='^never$'
for f in Image vk8s.cpio base.img data.img node.img control-plane.img; do
  touch "$VK8S_ASSETS/$f"
done
cat > "$VK8S_BIN" <<'STUB'
#!/bin/bash
echo "$*" >> "$LOG"
case "$*" in
  create*) touch "$HOME/running" ;;
  delete*) unlink "$HOME/running" ;;
  *'get nodes'*) echo 'bl   Ready   control-plane' ;;
  *'get deploy'*) echo 1 ;;
  *'version -o json'*) echo '{"serverVersion":{"gitVersion":"fixture"}}' ;;
esac
STUB
cat > "$tmp/bin/ps" <<'STUB'
#!/bin/bash
case "$*" in
  *pid=,comm=*)
    echo "  99999998 ${VK8S_BIN/./X}"
    if [[ -f $HOME/running ]]; then
      echo "  99999999 $VK8S_BIN"
      if [[ $CASE == changed && -e $HOME/sample ]]; then echo "  99999997 $VK8S_BIN"; fi
    fi ;;
  *time=*)
    if [[ -f $HOME/sample ]]; then echo '  1:00.48'; else touch "$HOME/sample"; echo '  0:59.88'; fi ;;
  *rss=*) echo '  2048' ;;
  *) exit 1 ;;
esac
STUB
cat > "$tmp/bin/footprint" <<'STUB'
#!/bin/bash
[[ $CASE != missing ]] || exit 1
echo 'phys_footprint: 1.5 GB'
STUB
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp"/bin/* "$VK8S_BIN"
bench=(bash scripts/bench/lightest.sh vk8s 0 1)
if "${bench[@]}"; then exit 1; fi
[[ ! -e $LOG ]]
for CASE in dirty missing changed good; do
  export CASE
  dir="$tmp/$CASE.[1] test"
  mkdir -p "$dir/.vk8s"
  if [[ $CASE == dirty ]]; then touch "$dir/.vk8s/keep"; fi
  : > "$LOG"
  if scripts/isolated.sh --home "$dir" "${bench[@]}" > "$tmp/csv"; then
    [[ $CASE == good ]]
    grep -q ',1536,2,1.0000,' "$tmp/csv"
  else
    [[ $CASE != good && ! -s $tmp/csv ]]
  fi
  if [[ $CASE == dirty ]]; then
    [[ -e $dir/.vk8s/keep && ! -s $LOG ]]
  else
    grep -qx 'delete bl' "$LOG"
    grep -qx 'cache stop' "$LOG"
    [[ ! -e $dir/running ]]
  fi
done
echo 'PASS isolated footprint benchmark'
