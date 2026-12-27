# Ticket 3: the pager's escalation goes to the people on the rotation, jo after 60 s and lee after 120 s. Edits
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: troubleshooting ticket 3"
# your copy of the pager's file, /root/oncall/pager.yaml (PyYAML, comments not kept), then puts it in use. Setting
# the same steps again changes nothing.
python3 - /root/oncall/pager.yaml <<'PY'
import sys, yaml
p = sys.argv[1]
c = yaml.safe_load(open(p))
c["escalation"] = [{"after": 60, "to": "jo"}, {"after": 120, "to": "lee"}]   # the team's policy (Scenario)
with open(p, "w") as f:
    f.write("# pyite-pager (rewritten by the solution for ticket 3)\n")
    yaml.safe_dump(c, f, sort_keys=False, default_flow_style=False)
PY
pyite-pager check -c /root/oncall/pager.yaml
oncall-alerts use yours
