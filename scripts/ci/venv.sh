#!/usr/bin/env bash
# Print the path of a CI venv for Python <version> built from requirements-dev.txt, building it first if
# needed. CI never uses the developer's .venv: a venv is keyed by the Python
# version and the hash of requirements-dev.txt and is never changed once built, so an agent's pip install
# can't change what CI runs, and a change to the requirements builds a fresh one.
#
#   usage: scripts/ci/venv.sh 3.12        -> <cache>/pyite-ci/venv-py3.12-<hash>
#
# <cache> is ~/Library/Caches on a Mac and ${XDG_CACHE_HOME:-~/.cache} on Linux (PYITE_CI_CACHE overrides).
# The interpreter is python<version> on PATH (Mac: brew install python@3.12; Linux runners:
# infra/runner/install-linux.sh; infra/runner/README.md).
set -euo pipefail
ver="${1:?usage: venv.sh <python version, e.g. 3.12>}"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
req="$repo/requirements-dev.txt"
py="$(command -v "python$ver" || true)"
if [[ -z "$py" ]]; then
  echo "::error::python$ver is not installed on runner ${RUNNER_NAME:-$(hostname)}. One-time setup: Mac: brew install python@$ver; Linux: infra/runner/install-linux.sh (infra/runner/README.md)" >&2
  exit 1
fi
if command -v sha256sum >/dev/null; then hash="$(sha256sum "$req" | cut -c1-12)"; else hash="$(shasum -a 256 "$req" | cut -c1-12)"; fi
if [[ "$(uname -s)" == Darwin ]]; then base="$HOME/Library/Caches"; else base="${XDG_CACHE_HOME:-$HOME/.cache}"; fi
cache="${PYITE_CI_CACHE:-$base/pyite-ci}"
venv="$cache/venv-py$ver-$hash"
if [[ ! -x "$venv/bin/python" ]]; then
  # built under a temporary name, then renamed into place in one step, so a job never sees half a venv.
  # Two jobs building at once: the second rename fails and that job uses the first one's venv. Scripts
  # pip writes into bin/ carry the temporary path in their #! line, so CI calls tools as `python -m ...`
  # (ruff and shellcheck are plain binaries).
  mkdir -p "$cache"
  tmp="$venv.tmp$$"
  echo "building $venv with $py" >&2
  "$py" -m venv "$tmp" >&2
  "$tmp/bin/python" -m pip install -q --disable-pip-version-check -r "$req" >&2
  "$tmp/bin/python" -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$tmp" "$venv" 2>/dev/null \
    || rm -rf "$tmp"
fi
"$venv/bin/python" -c 'import sys, yaml; print(f"python {sys.version.split()[0]}, PyYAML {yaml.__version__}", file=sys.stderr)'
echo "$venv"
