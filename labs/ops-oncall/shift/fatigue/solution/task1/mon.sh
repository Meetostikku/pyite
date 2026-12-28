# Task 1: a shift with the configuration as found. The workbook plays the whole shift from the Runs tab; the
set -eu; set -o pipefail 2>/dev/null || true
# solution plays the short one (about 70 s) in the background, so the next tasks can go on.
echo "solution: step 1/2, is the pager running?"
curl --max-time 20 --retry 3 -sf http://127.0.0.1:9095/healthz >/dev/null || { echo "solution: the pager doesn't answer on :9095"; exit 1; }
echo "solution: step 2/2, the found configuration, then a short shift in the background (/var/log/oncall-play1.log)"
rm -f /var/lib/oncall/.play1.done
setsid sh -c 'oncall-alerts use found && oncall-shift play --short > /var/log/oncall-play1.log 2>&1; touch /var/lib/oncall/.play1.done' </dev/null >/dev/null 2>&1 &
