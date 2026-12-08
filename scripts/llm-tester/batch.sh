#!/usr/bin/env bash
# Overnight: run the lab tester on every lab in a list, WORKERS at a time (default 1, a steady background rate; Ollama serves
# OLLAMA_NUM_PARALLEL=2). Keeps the Mac awake while it runs.
# usage: nohup caffeinate -i ./batch.sh overnight.txt > logs/batch.out 2>&1 &      WORKERS=1 for one at a time
# list format: "<lab-id> <workbook path under labs/>" per line
set -uo pipefail
cd "$(dirname "$0")"
LIST=$1; mkdir -p logs reports
SUM=reports/SUMMARY-$(date +%Y%m%d).md
ts() { date '+%H:%M:%S'; }

# wait for any module review still running in the VM, so two heavy labs don't share 16 GB
while limactl shell pyite -- pgrep -f review-labs.py >/dev/null 2>&1; do
  echo "$(ts) waiting for a module review in the VM to finish"; sleep 120
done

{ echo "# Lab tester run $(date '+%Y-%m-%d %H:%M')"; echo; echo "| Lab | Result | Turns | Findings |"; echo "|---|---|---|---|"; } > "$SUM"
WORKERS=${WORKERS:-1}   # background rate: one tester at a time
# troubleshooting labs are left out: the local model cannot work planted faults; Claude runs their acceptance instead
LABS=(); while IFS= read -r l; do LABS+=("$l"); done < <(grep -v -e '^#' -e '^[[:space:]]*$' -e '^[^ ]*-troubleshooting ' "$LIST"); total=${#LABS[@]}
# Labs of one series share containers (nf-<series>-<node>), so a worker takes whole series: never two
# labs of the same series at once. Series = the lab id before its "-NN-" step number.
series() { sed -E 's/-[0-9]{2}-.*$//' <<< "$1"; }
SERIES=(); for l in "${LABS[@]}"; do s=$(series "${l%% *}"); [[ " ${SERIES[*]:-} " == *" $s "* ]] || SERIES+=("$s"); done
worker() {   # worker w takes every WORKERS-th series, in list order
  local w=$1 i j lab path r res turns finds
  for ((j = w; j < ${#SERIES[@]}; j += WORKERS)); do for ((i = 0; i < total; i++)); do
    read -r lab path <<< "${LABS[$i]}"; [[ "$(series "$lab")" == "${SERIES[$j]}" ]] || continue
    echo "$(ts) [w$w $((i + 1))/$total] $lab"
    MAX_TURNS=30 ./run-test.sh "$lab" "$path" </dev/null > /dev/null 2>&1
    r=reports/$lab.md
    res=$(grep -m1 -o 'Result: \**[A-Z]*' "$r" 2>/dev/null | tr -d '*' | awk '{print $2}')
    turns=$(grep -o 'turns=[0-9]*' "logs/$lab.log" | tail -1 | cut -d= -f2)
    finds=$(awk '/^## Findings/{f=1;next} /^## /{f=0} f && /^\| *[0-9]+ *\|/' "$r" 2>/dev/null | wc -l | tr -d ' ')
    echo "| \`$lab\` | ${res:-NO REPORT} | ${turns:-?} | $finds |" >> "$SUM"
    echo "$(ts) [w$w]   $lab -> ${res:-NO REPORT}, $finds findings"
  done; done
}
for ((w = 0; w < WORKERS; w++)); do worker $w & sleep 20; done   # stagger the starts
wait
ollama stop pyite-tester:latest >/dev/null 2>&1
echo "$(ts) all done; summary in $SUM"
