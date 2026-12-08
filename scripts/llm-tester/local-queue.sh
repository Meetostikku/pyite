#!/usr/bin/env bash
# Local-model work for the release, one job at a time (only one model fits beside the VM on a 36 GB Mac):
#   1. leak hunt over every troubleshooting lab (no VM),  2. H1 checklists per module (no VM),
#   3. the lab tester over a list (labs in the VM; batch.sh waits for module reviews to finish).
# Run from the runtime folder (~/Workspace/pyite-llm, see README):
#   nohup caffeinate -i ./local-queue.sh release.txt > logs/local-queue.out 2>&1 &
set -uo pipefail
cd "$(dirname "$0")"; mkdir -p logs
R=~/Workspace/pyite; PY=$R/.venv/bin/python
ts() { date '+%Y-%m-%d %H:%M:%S'; }
echo "$(ts) leak hunt";   $PY $R/scripts/llm-tester/leak-hunt.py > logs/leak-hunt.out 2>&1
echo "$(ts) H1 sheets";   $PY $R/scripts/llm-tester/h1-prep.py   > logs/h1-prep.out 2>&1
echo "$(ts) lab tester";  ./batch.sh "${1:-release.txt}" > logs/batch.out 2>&1
echo "$(ts) done"
