# Ticket 1: jo's working-hours interval read in the office's time zone. Edits your copy, /root/oncall/alertmanager.yml,
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: troubleshooting ticket 1"
# with PyYAML (its comments are not kept), then puts it in use. Setting the same value again changes nothing.
python3 - /root/oncall/alertmanager.yml <<'PY'
import re, sys, yaml
p = sys.argv[1]
class Dumper(yaml.SafeDumper):   # clock times stay quoted strings ('08:00'), as Alertmanager's docs write them
    pass
Dumper.add_representer(str, lambda d, s: d.represent_scalar("tag:yaml.org,2002:str", s, style="'" if re.fullmatch(r"\d\d:\d\d", s) else None))
c = yaml.safe_load(open(p))
def walk(r):
    for x in r.get("routes") or []:
        yield x
        yield from walk(x)
names = {n for r in walk(c["route"]) if r.get("receiver") == "pager-jo" for n in r.get("active_time_intervals") or []}
for ti in c.get("time_intervals") or []:
    if ti["name"] in names:
        for entry in ti.get("time_intervals") or []:
            entry["location"] = "America/Denver"   # an IANA name: Alertmanager follows the office's winter and summer time
with open(p, "w") as f:
    f.write("# Copperleaf's Alertmanager configuration (rewritten by the solution for ticket 1)\n")
    yaml.dump(c, f, Dumper=Dumper, sort_keys=False, default_flow_style=False)
PY
oncall-alerts use yours
