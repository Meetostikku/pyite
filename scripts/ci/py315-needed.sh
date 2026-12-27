#!/usr/bin/env bash
# Does this change need the unit tests on Python 3.15? Prints 1 or 0 (and why, on stderr).
#
#   usage: scripts/ci/py315-needed.sh <event> <base-sha> <head-sha>
#
# 3.15 is the Mac's Homebrew Python, run to catch what the next Ubuntu's Python will break. That can only
# change when Python code, its requirements or the CI setup change, so a pull request that touches only
# labs/, docs/ or the UI's JS/HTML skips the 3.15 run (the job still reports success, so the required check
# `ci / unit (3.15) (pull_request)` is satisfied). Nightly, by hand, and any doubt (no base, git failing)
# run it. CI review 2026-12-21: 3.15 unit is ~3.5 min of runner time on every pull request.
set -uo pipefail
event="${1:-}"; base="${2:-}"; head="${3:-}"
if [[ "$event" != pull_request ]]; then echo "event $event: 3.15 runs" >&2; echo 1; exit 0; fi
if [[ -z "$base" || -z "$head" ]] || ! files="$(git diff --name-only "$base...$head" 2>/dev/null)"; then
  echo "no usable base: 3.15 runs" >&2; echo 1; exit 0
fi
if hit="$(grep -E '^(labctl/.*\.py|labctl/tests/|labctl/labctl$|requirements.*\.txt|ruff\.toml|pyproject\.toml|scripts/.*\.(py|sh)$|\.gitea/)' <<<"$files" | head -3)" && [[ -n "$hit" ]]; then
  echo "python-relevant change ($(head -1 <<<"$hit")): 3.15 runs" >&2; echo 1
else
  echo "no Python, requirements or CI change: 3.15 skipped" >&2; echo 0
fi
