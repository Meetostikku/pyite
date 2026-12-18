#!/usr/bin/env bash
# Run what CI's required checks run, on this machine, before pushing a branch or a merge train, so the
# one CI runner only confirms what already passes. Uses the same venvs as CI (scripts/ci/venv.sh), never
# the developer's .venv, and needs no VM.
#
#   scripts/dev/precheck.sh            # unit (3.12), lint, validate, DCO: about 2 minutes
#   scripts/dev/precheck.sh --full     # also unit on 3.15 and the browser UI tests (several minutes)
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
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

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

run "unit tests (Python 3.12)" "$v312/bin/python" -m pytest labctl/tests -q -p no:cacheprovider
if [[ $full == 1 ]]; then
  run "unit tests (Python 3.15)" "$v315/bin/python" -m pytest labctl/tests -q -p no:cacheprovider
fi
run "ruff" "$v315/bin/ruff" check --output-format=concise .
# word splitting of the globs is intended: the same file list CI checks
# shellcheck disable=SC2086
run "shellcheck" "$v315/bin/shellcheck" scripts/*.sh scripts/ci/*.sh vm/*.sh
run "labctl validate (every lab)" "$v315/bin/python" labctl/labctl validate
run "fault-leak lint" "$v315/bin/python" scripts/ci/leak-lint.py
run "curriculum tables" "$v315/bin/python" scripts/curriculum-status.py --check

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
