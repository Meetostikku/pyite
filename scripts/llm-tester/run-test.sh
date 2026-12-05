#!/usr/bin/env bash
# Run the local-model lab tester on one lab until it writes its report (or MAX_TURNS runs out).
# usage: ./run-test.sh <lab-id> <workbook path under /pyite/labs>
# Watch: tail -f logs/<lab>.log   (or open the lab in the PYITE UI)
set -uo pipefail
cd "$(dirname "$0")"
LAB=$1; WB=$2; MODEL=${MODEL:-ollama/pyite-tester:latest}; MAX_TURNS=${MAX_TURNS:-25}
mkdir -p logs reports
LOG=logs/$LAB.log; : > "$LOG"
SES=ses_pyite_${LAB//[^a-zA-Z0-9]/_}_$(date +%s)   # own session: with parallel workers, -c would resume another worker's run
ts() { date '+%H:%M:%S'; }
CUTS=${CUTS:-3}   # this many cut-off tool calls means the model's context is full: retrying can't help
cuts() { grep -c "error parsing tool call" "$LOG"; }
oc() {   # one opencode run, stopped early once the context is full (it would retry the same cut-off forever)
  opencode run "$@" >> "$LOG" 2>&1 &
  local pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( $(cuts) >= CUTS )); then
      pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null
      echo "$(ts) context full: $(cuts) cut-off tool calls, stopping $LAB" >> "$LOG"; break
    fi
    sleep 10
  done
  wait "$pid" 2>/dev/null
}
echo "$(ts) start $LAB model=$MODEL" | tee -a "$LOG"
oc --session "$SES" --model "$MODEL" --title "lab-test $LAB" --file TESTER.md \
  "Follow the attached TESTER.md instructions exactly. Lab id: $LAB. Work through the whole lab without stopping and without asking me anything; I am not here to answer. Finish with the report. Use the bash tool for every command (there is no execute tool). Start by reading the workbook with this command: limactl shell pyite -- sudo -n labctl show $LAB"
grep -q "Model unavailable" "$LOG" && { echo "$(ts) model unavailable: $MODEL (run: opencode reload)" | tee -a "$LOG"; exit 2; }
for ((t = 2; t <= MAX_TURNS; t++)); do
  grep -q "^# Lab test:" "$LOG" && break
  (( $(cuts) >= CUTS )) && break
  echo "$(ts) turn $t" >> "$LOG"
  oc --session "$SES" --model "$MODEL" \
    "Continue with the next step of TESTER.md for $LAB. Don't ask me anything and don't stop: run the next command yourself. When every step is done, stop the lab and write the report."
done
sed 's/\x1b\[[0-9;]*m//g' "$LOG" | awk '/^# Lab test:/{p=1} p' > "reports/$LAB.md"
if [[ ! -s reports/$LAB.md ]] && (( $(cuts) >= CUTS )); then   # no report: say why, so batch.sh lists it (OVERFLOW) for Claude
  printf '# Lab test: %s\n\nResult: OVERFLOW\n\nThe model ran out of context (%s cut-off tool calls) before finishing. Claude checks this lab by hand.\n' "$LAB" "$(cuts)" > "reports/$LAB.md"
fi
limactl shell pyite -- sudo -n labctl stop "$LAB" >/dev/null 2>&1 || true
echo "$(ts) done $LAB turns=$((t > MAX_TURNS ? MAX_TURNS : t)) report=$( [ -s reports/$LAB.md ] && echo yes || echo NO)" | tee -a "$LOG"
