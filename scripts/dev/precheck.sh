#!/usr/bin/env bash
# Run what CI's required checks run, on this machine, before pushing a branch or a merge train, so the
# one CI runner only confirms what already passes. Uses the same venvs as CI (scripts/ci/venv.sh), never
# the developer's .venv, and needs no VM.
#
#   scripts/dev/precheck.sh            # unit (3.12), lint, validate, DCO: about 2 minutes
#   scripts/dev/precheck.sh --full     # also unit on 3.15 and the browser UI tests (several minutes);
#                                      # one --full at a time per machine, others wait (PYITE_PRECHECK_NOLOCK=1 skips)
#   scripts/dev/precheck.sh --base X   # the DCO check's base (default: local/main)
#
# Exits non-zero if any check fails, with a summary at the end. Lab acceptance tests still run in the
# VM (scripts/test-labs.sh), as CONTRIBUTING.md says: CI's labs job can't be checked here.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
full=0
base=local/main
while [[ $# -gt 0 ]]; do
  case "$1" in
    --full) full=1 ;;
    --base) base="${2:?--base needs a ref}"; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# One --full run at a time on this machine: parallel browser test runs overload the Mac and make the
# UI tests flaky. Waits for the other run to finish; PYITE_PRECHECK_NOLOCK=1 skips the wait.
if [[ $full == 1 && -z "${PYITE_PRECHECK_LOCKED:-}" && -z "${PYITE_PRECHECK_NOLOCK:-}" ]]; then
  lock=/tmp/pyite-precheck-full.lock   # fixed path: sessions can have different TMPDIRs
  export PYITE_PRECHECK_LOCKED=1
  if command -v flock >/dev/null; then
    exec 8>"$lock"
    flock -n 8 || { echo "waiting for another precheck --full on this machine…"; flock 8; }
  elif command -v lockf >/dev/null; then
    lockf -s -t 0 "$lock" true 2>/dev/null || echo "waiting for another precheck --full on this machine…"
    exec lockf -s "$lock" "$0" --full --base "$base"
  fi
fi

results=()
fails=0
run() {   # run <name> <command...>: run a check, keep its output only if it fails
  local name="$1"; shift
  local log
  log="$(mktemp -t precheck)"
  printf '%-34s' "$name"
  local t0=$SECONDS
  if "$@" >"$log" 2>&1; then
    printf 'ok   (%ss)\n' $((SECONDS - t0))
    results+=("ok    $name")
  else
    printf 'FAIL (%ss)\n' $((SECONDS - t0))
    tail -n 30 "$log" | sed 's/^/    /'
    results+=("FAIL  $name")
    fails=$((fails + 1))
  fi
  rm -f "$log"
}

v312="$(scripts/ci/venv.sh 3.12)" || exit 2
v315="$(scripts/ci/venv.sh 3.15)" || exit 2

# the same files as one pytest run, as 4 processes (scripts/ci/unit-parallel.sh, as CI does; #1606)
uout="$(mktemp -d -t precheck-unit)"
run "unit tests (Python 3.12)" scripts/ci/unit-parallel.sh "$v312/bin/python" "$uout/312" 4
if [[ $full == 1 ]]; then
  run "unit tests (Python 3.15)" scripts/ci/unit-parallel.sh "$v315/bin/python" "$uout/315" 4
fi
rm -rf "$uout"
run "ruff" "$v315/bin/ruff" check --output-format=concise .
# word splitting of the globs is intended: the same file list CI checks
# shellcheck disable=SC2086
run "shellcheck" "$v315/bin/shellcheck" scripts/*.sh scripts/ci/*.sh vm/*.sh
# PYITE_PRECHECK_VALIDATE_LABS (set by the pipeline's prehandover when a branch touches only lab folders and docs):
# validate just those labs, or none when it is empty. Gitea CI's validate job still checks every lab on the stacked
# tree, so a full validate per branch is repeated work (main, Dec 24). Unset: every lab, as before.
if [[ -z "${PYITE_PRECHECK_VALIDATE_LABS+x}" ]]; then
  run "labctl validate (every lab)" "$v315/bin/python" labctl/labctl validate
elif [[ -n "$PYITE_PRECHECK_VALIDATE_LABS" ]]; then
  # word splitting is intended: one argument per lab id
  # shellcheck disable=SC2086
  run "labctl validate (changed labs)" "$v315/bin/python" labctl/labctl validate $PYITE_PRECHECK_VALIDATE_LABS
else
  printf '%-34s%s\n' "labctl validate" "skipped: no lab changed (CI validates every lab)"
fi
run "fault-leak lint" "$v315/bin/python" scripts/ci/leak-lint.py
run "curriculum tables" "$v315/bin/python" scripts/curriculum-status.py --check
run "public snapshot names (HEAD)" "$v315/bin/python" infra/mirror/public_snapshot.py --dry-run --source HEAD

dco() {   # every commit since $base carries a Signed-off-by line
  local c bad=0
  for c in $(git rev-list "$base..HEAD"); do
    if ! git log -1 --format=%B "$c" | grep -q '^Signed-off-by: '; then
      echo "no Signed-off-by: $(git log -1 --format='%h %s' "$c")"; bad=1
    fi
  done
  return $bad
}
run "DCO sign-off (since $base)" dco

if [[ $full == 1 ]]; then
  ui() {
    cd scripts/ui-tests || return 1
    npm ci --offline --no-audit --no-fund || return 1
    PYITE_UI_TEST_PORT="${PYITE_UI_TEST_PORT:-8199}" PYITE_PY="$v315/bin/python" npx playwright test
  }
  run "browser UI tests" ui
fi

echo
printf '%s\n' "${results[@]}"
if [[ $fails -gt 0 ]]; then
  echo "$fails check(s) failed"
  exit 1
fi
echo "all checks passed"
