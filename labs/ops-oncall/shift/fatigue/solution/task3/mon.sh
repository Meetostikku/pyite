# Task 3: once task 1's shift has ended, your configuration in use and the same shift again (in the background,
set -eu; set -o pipefail 2>/dev/null || true
# at most 200 s of waiting for task 1's shift; what happened is in /var/log/oncall-play2.log)
echo "solution: step 1/1, after task 1's shift: your configuration and the same short shift (/var/log/oncall-play2.log)"
setsid sh -c 'for i in $(seq 200); do [ -f /var/lib/oncall/.play1.done ] && break; sleep 1; done
  [ -f /var/lib/oncall/.play1.done ] || { echo "solution: task 1 shift did not end within 200 s" > /var/log/oncall-play2.log; exit 1; }
  oncall-alerts use yours && oncall-shift play --short > /var/log/oncall-play2.log 2>&1' </dev/null >/dev/null 2>&1 &
