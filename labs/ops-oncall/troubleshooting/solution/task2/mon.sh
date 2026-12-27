# Ticket 2: no route sends a critical shop alert to jo alone, ahead of the rotation's routes. Removes every route
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: troubleshooting ticket 2"
# to pager-jo that isn't limited to her working hours, in your copy (PyYAML, comments not kept), then puts it in
# use. Run again, it finds nothing more to remove.
python3 - /root/oncall/alertmanager.yml <<'PY'
import re, sys, yaml
p = sys.argv[1]
class Dumper(yaml.SafeDumper):   # clock times stay quoted strings ('08:00'), as Alertmanager's docs write them
    pass
Dumper.add_representer(str, lambda d, s: d.represent_scalar("tag:yaml.org,2002:str", s, style="'" if re.fullmatch(r"\d\d:\d\d", s) else None))
c = yaml.safe_load(open(p))
def prune(r):
    keep = [x for x in r.get("routes") or [] if not (x.get("receiver") == "pager-jo" and not x.get("active_time_intervals"))]
    for x in keep:
        prune(x)
    if "routes" in r:
        r["routes"] = keep
prune(c["route"])
with open(p, "w") as f:
    f.write("# Copperleaf's Alertmanager configuration (rewritten by the solution for ticket 2)\n")
    yaml.dump(c, f, Dumper=Dumper, sort_keys=False, default_flow_style=False)
PY
oncall-alerts use yours
