#!/usr/bin/env bash
# Run lab acceptance (scripts/ci/accept.py -> scripts/test-labs.py) in the lab VM on THIS checkout's files,
# from the Mac runner. The VM mounts the developer's checkout at /pyite, not the CI checkout, so the
# commit's labctl/, labs/, scripts/, images and security/ (defense tests) are copied into the VM first (/var/tmp/pyite-ci/<run>)
# and run from there; the copy is removed afterwards.
#
#   scripts/ci/labs-in-vm.sh <out-dir> [accept.py args...]
#   scripts/ci/labs-in-vm.sh out basics-linux                    # the basics-linux series
#   scripts/ci/labs-in-vm.sh out --all --shard 1/4               # a nightly shard
#
# Writes <out-dir>/test-labs.log and <out-dir>/junit-labs.xml. Env: PYITE_VM (pyite), LAB_SLOTS (1: lab
# runs from CI at once in the VM; a run waits for a free slot), MIN_FREE_GB, SETTLE, WAIT,
# PYITE_CI_SRC=worktree to copy the working tree instead of HEAD (trying it out by hand).
# The VM is shared with people and agents, so CI runs its labs under its own lab prefix (PYITE_LAB_PREFIX=ci,
# Gitea #271): lab <id> runs as ci--<id>, next to anyone's own copy of the same lab, and CI's stops touch
# only ci-- labs. accept.py skips a lab only when another CI run has it up (SKIP-BUSY).
set -euo pipefail
out="${1:?usage: labs-in-vm.sh <out-dir> [accept.py args...]}"; shift
repo="$(cd "$(dirname "$0")/../.." && pwd)"
vm="${PYITE_VM:-pyite}"
mkdir -p "$out"

if [[ "$(limactl list --format '{{.Status}}' "$vm" 2>/dev/null)" != "Running" ]]; then
  echo "::error::the lab VM '$vm' is not running (vm/up.sh); CI does not start or restart it"
  exit 1
fi
dir="/var/tmp/pyite-ci/run-${GITHUB_RUN_ID:-local}-$$"
paths=(labctl labs scripts images images.yaml security)   # security/defense-tests: test hosts (role: tester) bind it (#708)
if [[ "${PYITE_CI_SRC:-}" == worktree ]]; then
  COPYFILE_DISABLE=1 tar --no-xattrs -C "$repo" -cf - --exclude node_modules --exclude __pycache__ --exclude .state "${paths[@]}"
else
  git -C "$repo" archive --format=tar HEAD -- "${paths[@]}"
fi | limactl shell "$vm" -- sudo bash -c "mkdir -p '$dir' && tar -x -C '$dir'"

# shellcheck disable=SC2329  # called by the EXIT trap
cleanup() { limactl shell "$vm" -- sudo rm -rf "$dir" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# one slot (a lock file) per concurrent CI lab run; flock holds it until the run ends
slots="${LAB_SLOTS:-1}"
set +e
# shellcheck disable=SC2016  # the script runs in the VM: its $ expand there
limactl shell "$vm" -- sudo env PYITE_LAB_PREFIX=ci "SETTLE=${SETTLE:-20}" "WAIT=${WAIT:-180}" "MIN_FREE_GB=${MIN_FREE_GB:-6}" \
  "PATH=$dir/labctl:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" bash -c '
    dir=$0 slots=$1; shift
    slot=""
    for i in $(seq 1 "$slots"); do
      exec 9>"/var/tmp/pyite-ci/slot-$i.lock"
      if flock -n 9; then slot=$i; break; fi
    done
    if [[ -z "$slot" ]]; then
      echo "waiting for a free CI lab slot"
      exec 9>/var/tmp/pyite-ci/slot-1.lock; flock 9
    fi
    cd "$dir" && exec python3 scripts/ci/accept.py --junit "$dir/junit-labs.xml" "$@"' "$dir" "$slots" "$@" 2>&1 | tee "$out/test-labs.log"
rc=${PIPESTATUS[0]}
set -e
limactl shell "$vm" -- sudo cat "$dir/junit-labs.xml" > "$out/junit-labs.xml" 2>/dev/null || rm -f "$out/junit-labs.xml"
exit "$rc"
