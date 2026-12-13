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
  create*)
    if [[ $CASE == good ]]; then
      [[ $# == 2 && $2 == bl && $KUBECONFIG == "$HOME/.kube/config" ]] || exit 1
      [[ -z ${VK8S_ASSETS+x} && -z ${VK8S_GOMAXPROCS+x} && -z ${VK8S_IDLE_SLEEP+x} ]] || exit 1
      [[ -z ${VK8S_LAYER_COMPRESSION+x} && -z ${VK8S_PIN_SERVICES+x} ]] || exit 1
      [[ -z ${CPUS+x} && -z ${MEM_MIB+x} ]] || exit 1
      touch "$KUBECONFIG"
    elif [[ $CASE == local ]]; then
      [[ -d $VK8S_ASSETS && $VK8S_IDLE_SLEEP == 0 ]] || exit 1
    elif [[ $CASE == low ]]; then
      [[ $VK8S_GOMAXPROCS == 1 && $VK8S_IDLE_SLEEP == 0 ]] || exit 1
      [[ -z $VK8S_PIN_SERVICES && -z $VK8S_TIMER_SLACK_MS ]] || exit 1
      [[ $4 == -f ]] && grep -q -- '--watch-cache=false' "$5" || exit 1
    fi
    touch "$HOME/running" ;;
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
export VK8S_GOMAXPROCS=1 VK8S_IDLE_SLEEP=0 VK8S_LAYER_COMPRESSION=xz-arm64 VK8S_PIN_SERVICES=1
export CPUS=1 MEM_MIB=1536
for CASE in dirty missing changed good; do
  export CASE
  dir="$tmp/$CASE.[1] test"
  mkdir -p "$dir/.vk8s"
  if [[ $CASE == dirty ]]; then touch "$dir/.vk8s/keep"; fi
  : > "$LOG"
  if scripts/isolated.sh --home "$dir" "${bench[@]}" > "$tmp/csv"; then
    [[ $CASE == good ]]
    grep -qx 'create bl' "$LOG"
    grep -q '^vk8s,default,default,fixture,' "$tmp/csv"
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
: > "$LOG"
if scripts/isolated.sh --home "$tmp/asleep" bash scripts/bench/lightest.sh vk8s 5 10; then exit 1; fi
[[ ! -s $LOG ]]
export CASE=local
scripts/isolated.sh --home "$tmp/local" bash scripts/bench/lightest.sh vk8s-local 0 1 > "$tmp/csv"
grep -qx 'create bl --connect=false --cpus 1 --memory 1536' "$LOG"
grep -q '^vk8s-local,1,1536,fixture,' "$tmp/csv"
export CASE=low VK8S_PIN_SERVICES=1 VK8S_TIMER_SLACK_MS=5
unset CPUS MEM_MIB
for size in 1,1536 2,2048; do
  if [[ $size == 2,2048 ]]; then export CPUS=2 MEM_MIB=2048; fi
  : > "$LOG"
  scripts/isolated.sh --home "$tmp/low-$size" bash scripts/bench/lightest.sh vk8s-low-idle 0 1 > "$tmp/csv"
  grep -q "^vk8s-low-idle,$size,fixture," "$tmp/csv"
  grep -Fxq "create bl --connect=false -f docs/examples/low-idle-cpu.yaml --cpus ${size%,*} --memory ${size#*,}" "$LOG"
  grep -qx 'delete bl' "$LOG"
  grep -qx 'cache stop' "$LOG"
done
echo 'PASS isolated footprint benchmark'
