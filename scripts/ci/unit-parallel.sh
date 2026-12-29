#!/usr/bin/env bash
# Run labctl/tests as N pytest processes side by side, split by test file, and fail if any of them fails.
# The same tests as one `pytest labctl/tests` run (the files are only divided, none is left out), in about a
# quarter of the time: one process took 516 s of a CI run's critical path on Dec 24 (Gitea #1606).
#
#   usage: scripts/ci/unit-parallel.sh <python> <out dir> [N, default 4]
#
# Each process has its own TMPDIR, its own JUnit file (out/junit-unit-<i>.xml) and log (out/pytest-<i>.log);
# the logs are printed at the end, failing ones last. Files are dealt out longest first by their test time in
# scripts/ci/unit-times.txt ("<seconds> <file>", from a JUnit run; a file not listed counts as 5 s), so the
# processes end at about the same time. Files that open real sockets or share state outside tmp_path run in
# the first process, one after another (SERIAL below).
set -uo pipefail
py="${1:?usage: unit-parallel.sh <python> <out dir> [N]}"; out="${2:?out dir}"; n="${3:-4}"
repo="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$repo" || exit 2
mkdir -p "$out"
SERIAL="test_webproxy.py test_ui_socket.py test_probes.py test_windows_localhost.py"
buckets="$("$py" - "$n" "$SERIAL" <<'EOF'
import sys, pathlib
n, serial = int(sys.argv[1]), set(sys.argv[2].split())
times = {}
t = pathlib.Path("scripts/ci/unit-times.txt")
if t.exists():
    for line in t.read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            s, f = line.split(None, 1); times[f.strip()] = float(s)
files = sorted(str(p) for p in pathlib.Path("labctl/tests").glob("test_*.py"))
# #1929: a file missing from unit-times.txt is guessed at 5 s, which went stale silently (a 280 s file overloaded a process)
miss = [f for f in files if f not in times]
if miss: print(f"unit-parallel: WARNING: {len(miss)} test file(s) missing from scripts/ci/unit-times.txt (counted as 5 s): "
               + " ".join(pathlib.Path(f).name for f in miss), file=sys.stderr)
load, out = [0.0] * n, [[] for _ in range(n)]
for f in files:
    if pathlib.Path(f).name in serial: out[0].append(f); load[0] += times.get(f, 5.0)
for f in sorted((f for f in files if pathlib.Path(f).name not in serial), key=lambda f: -times.get(f, 5.0)):
    i = load.index(min(load)); out[i].append(f); load[i] += times.get(f, 5.0)
for b, s in zip(out, load): print(f"{int(s)}\t" + " ".join(b))   # "<estimated seconds><tab><files>"
EOF
)" || exit 2
# A hung test (Gitea #1744: a process stopped mid-run with no failing test, killed from outside at 15 min) names
# itself: a process still running after UNIT_PROC_TIMEOUT s (default 600; the slowest takes ~5 min) gets SIGABRT,
# which Python's faulthandler (-X faulthandler) answers with every thread's stack before it exits; the log's last line
# then names the test it was in. Plain bash, no `timeout`: macOS has none. (No per-test dump while the test goes on:
# dumping a live process's threads crashed one mid-dump, "Fatal Python error: Aborted", failing a passing run.)
# The limit is per process: max(UNIT_PROC_TIMEOUT, 3 x the process's estimated seconds) (Gitea #1929: a process with
# 430 s of work was "HUNG" at 600 s on a busy Mac, in whichever test it had reached; nothing hung).
per_proc_min="${UNIT_PROC_TIMEOUT:-600}"
# UNIT_COVERAGE=1: each process runs under coverage.py (one data file per process, combined at the end into
# $out/coverage.txt and $out/coverage.json, lines of labctl/pyite only). Information only: no threshold fails the run.
cov=()
if [[ -n "${UNIT_COVERAGE:-}" ]]; then
  rm -f "$out"/.coverage "$out"/.coverage.*
  cov=(-m coverage run --parallel-mode --data-file="$out/.coverage" --source=labctl/pyite)
fi
pids=(); dogs=(); i=0
while IFS=$'\t' read -r est files; do
  [[ -z "$files" ]] && continue
  per_proc=$(( est * 3 > per_proc_min ? est * 3 : per_proc_min ))
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2086  # one file per word
  TMPDIR="$tmp" "$py" -X faulthandler ${cov[@]+"${cov[@]}"} -m pytest $files -q -p no:cacheprovider \
    --junitxml="$out/junit-unit-$i.xml" > "$out/pytest-$i.log" 2>&1 &
  pid=$!; pids+=("$pid")
  # none of the step's own fds: a guard (or its sleep) left holding the step's stdout would keep the CI step open
  # (#1757); its one line goes to a file of its own. stderr: bash's "Terminated" notice when its sleep is stopped
  ( exec >/dev/null 2>&1 </dev/null
    sleep "$per_proc"
    if kill -0 "$pid" 2>/dev/null; then
      # its own file: pytest writes the log at its own offset, over anything appended to it
      echo "unit-parallel: process $i still running after ${per_proc}s: stopped it with its stacks (#1744)" > "$out/hung-$i.txt"
      kill -ABRT "$pid"
    fi ) &
  dogs+=("$!"); i=$((i + 1))
done <<< "$buckets"
rc=0; j=0; bad=()
for p in "${pids[@]}"; do
  wait "$p"; r=$?
  # stop the guard's sleep, not the guard: it then finds the process gone and ends quietly (killing the subshell
  # printed bash's "Terminated" job notice into every log, and left its sleep running)
  pkill -P "${dogs[$j]}" sleep 2>/dev/null; wait "${dogs[$j]}" 2>/dev/null
  if [[ $r -ne 0 ]]; then rc=1; bad+=("$j"); else echo "=== process $j (exit 0) ==="; cat "$out/pytest-$j.log"; fi
  j=$((j + 1))
done
# #1929: UNIT_TIMES_LOG=<file> appends each file's measured seconds ("<epoch> <seconds> <file>", from the JUnit files)
# so unit-times.txt can be refreshed from real runs; unset (as in Gitea CI) it does nothing
if [[ -n "${UNIT_TIMES_LOG:-}" ]]; then
  "$py" - "$UNIT_TIMES_LOG" "$out"/junit-unit-*.xml <<'EOF' 2>/dev/null || true
import sys, time, collections, xml.etree.ElementTree as ET
acc = collections.Counter()
for x in sys.argv[2:]:
    try: root = ET.parse(x).getroot()
    except (OSError, ET.ParseError): continue
    for tc in root.iter("testcase"):
        cn = tc.get("classname", "")
        if cn.startswith("labctl.tests."): acc["labctl/tests/" + cn.split(".")[2] + ".py"] += float(tc.get("time") or 0)
with open(sys.argv[1], "a") as f:
    f.writelines(f"{int(time.time())} {s:.1f} {k}\n" for k, s in sorted(acc.items()))
EOF
fi
if [[ ${#cov[@]} -gt 0 ]]; then   # a coverage problem never fails the tests
  { "$py" -m coverage combine --quiet --data-file="$out/.coverage" "$out"/.coverage.* &&
    "$py" -m coverage report --data-file="$out/.coverage" --sort=cover > "$out/coverage.txt" &&
    "$py" -m coverage json --quiet --data-file="$out/.coverage" -o "$out/coverage.json" &&
    echo "=== coverage (labctl/pyite): $(tail -n 1 "$out/coverage.txt") ==="; } || echo "unit-parallel: coverage report failed (the tests' result stands)"
fi
# failing processes last, so a caller that keeps only the tail (precheck.sh) shows the failures
for j in ${bad[@]+"${bad[@]}"}; do
  echo "=== process $j FAILED ==="; cat "$out/pytest-$j.log"
  # a hang: the test it was in (the innermost labctl/tests frame of the dumped stacks), on one line at the end
  hung="$(grep -E '^  File ".*labctl/tests/test_[^"]*", line [0-9]+ in ' "$out/pytest-$j.log" | head -n 1 | sed -E 's/^  File "(.*labctl\/tests\/)?//; s/", line ([0-9]+) in /:\1 /')"
  if [[ -f "$out/hung-$j.txt" ]]; then
    cat "$out/hung-$j.txt"
    echo "=== process $j HUNG in: ${hung:-(no labctl/tests frame in the stacks)} ==="
  fi
done
exit $rc
