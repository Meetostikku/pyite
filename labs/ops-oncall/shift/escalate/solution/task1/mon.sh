# Task 1: an escalation policy in your copy of the pager's file, then in use (the whole file: safe to repeat)
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: escalate task1"
cat > /root/oncall/pager.yaml <<'YML'
# pyite-pager (docs/ITOPS_COMPONENTS.md §2). Alertmanager says who is primary (?to=you or ?to=jo); a page nobody
# acknowledges goes on to jo after 60 s and to lee after 120 s. A step whose person already has the page is skipped.
listen: 0.0.0.0:9095
public_url: http://192.168.0.12:9095
ntfy: http://127.0.0.1:2586
log: /var/log/pyite-pager.jsonl
timezone: UTC
people:
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
rotation:
  cycle: {minutes: 1440, people: [you], anchor: "00:00"}
escalation:
  - {after: 60, to: jo}
  - {after: 120, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
YML
oncall-alerts use yours
