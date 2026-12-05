#!/usr/bin/env bash
# Run the local-model GUI tester on one lab until it writes a report backed by real UI actions.
# usage: [WORKER=n] ./run-test.sh <lab-id>     Watch: the "Google Chrome for Testing" window, or tail -f logs/<lab>.log
# Parallel: each WORKER (1, 2, ...) gets its own gui-server port (8764+n), browser window, folder
# (workers/wN with .gui-port, read by gui.mjs) and opencode session. Run different labs per worker.
# The gui-server counts every learner action. A report written with fewer than MIN_ACTIONS actions is
# rejected (small models sometimes invent a whole run), and the model is told to do the work.
set -uo pipefail
cd "$(dirname "$0")"; HERE=$PWD
WORKER=${WORKER:-1}; PORT=$((8764 + WORKER)); WD=$HERE/workers/w$WORKER
mkdir -p "$WD"; cp opencode.json "$WD/"; ln -sf ../../TESTER.md "$WD/TESTER.md"; echo $PORT > "$WD/.gui-port"
LAB=$1; MODEL=${MODEL:-ollama/pyite-tester:latest}; MAX_TURNS=${MAX_TURNS:-25}; MIN_ACTIONS=${MIN_ACTIONS:-8}
mkdir -p logs reports
LOG=$HERE/logs/$LAB.log; : > "$LOG"
SES=ses_pyite_gui_${LAB//[^a-zA-Z0-9]/_}_$(date +%s)
G="node /Users/cburnham/Workspace/pyite/scripts/ui-tests/gui.mjs"; export GUI_PORT=$PORT
ts() { date '+%H:%M:%S'; }
count() { curl -s -X POST http://127.0.0.1:$PORT/_count; }
reports() { grep -c "^# Lab test:" "$LOG"; }
curl -s -m 2 -X POST http://127.0.0.1:$PORT/_count >/dev/null || {
  GUI_WINPOS="$(( (WORKER - 1) * 140 )),$(( (WORKER - 1) * 90 ))" nohup node /Users/cburnham/Workspace/pyite/scripts/ui-tests/gui-server.mjs > "logs/gui-server-w$WORKER.log" 2>&1 & sleep 5; }
echo "$(ts) start $LAB model=$MODEL worker=$WORKER port=$PORT" | tee -a "$LOG"
$G open "$LAB" >> "$LOG"; curl -s -X POST http://127.0.0.1:$PORT/_reset >/dev/null
osascript -e 'tell application "Google Chrome for Testing" to activate' >/dev/null 2>&1
cd "$WD"   # the model's gui commands run here and pick up .gui-port
opencode run --session "$SES" --model "$MODEL" --title "gui-test $LAB w$WORKER" --file TESTER.md \
  "Follow the attached TESTER.md instructions exactly. Lab id: $LAB. The lab page is already open. Your first command is: node /Users/cburnham/Workspace/pyite/scripts/ui-tests/gui.mjs workbook  -- run it now with your shell tool. Do every step with real gui commands; never describe a step you didn't run. Nobody is here to answer questions." >> "$LOG" 2>&1
grep -q "Model unavailable" "$LOG" && { echo "$(ts) model unavailable: $MODEL" | tee -a "$LOG"; exit 2; }
seen=$(reports); t=1
while (( t < MAX_TURNS )); do
  n=$(count); now=$(reports)
  if (( now > seen )); then
    (( n >= MIN_ACTIONS )) && break
    echo "$(ts) REJECTED report: only $n UI actions were run" >> "$LOG"; seen=$now
    msg="Your report is rejected: the UI log shows you ran only $n gui commands, so the report describes things that didn't happen. Do the lab now for real: run each step with the shell tool (node /Users/cburnham/Workspace/pyite/scripts/ui-tests/gui.mjs <action>), one at a time, then write the report from what the commands actually printed."
  else
    msg="Continue with the next step of TESTER.md for $LAB: run the next gui command yourself with the shell tool. Don't ask me anything. When every step is done, write the report."
  fi
  t=$((t + 1)); echo "$(ts) turn $t (actions so far: $n)" >> "$LOG"
  opencode run --session "$SES" --model "$MODEL" "$msg" >> "$LOG" 2>&1
done
n=$(count)
sed 's/\x1b\[[0-9;]*m//g' "$LOG" | awk '/^# Lab test:/{buf=""; p=1} p{buf=buf $0 "\n"} END{printf "%s", buf}' > "$HERE/reports/$LAB.md"
(( n < MIN_ACTIONS )) && printf '\n> **INVALID:** only %s UI actions were run; this report is not evidence of a test.\n' "$n" >> "$HERE/reports/$LAB.md"
$G stop >/dev/null 2>&1 || true
echo "$(ts) done $LAB turns=$t actions=$n report=$( [ -s "$HERE/reports/$LAB.md" ] && echo yes || echo NO)" | tee -a "$LOG"
