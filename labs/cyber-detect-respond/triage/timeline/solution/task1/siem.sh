# Task 1 (siem): open the case record with the attacker's address and the first time any source saw it.
# The times are the ones written in the lines themselves, converted to UTC.
mkdir -p /root/cases
python3 - <<'PY'
import json, re
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
A = "203.0.113.66"
R = "/var/log/remote/"
def jtime(line):
    return datetime.strptime(json.loads(line)["timestamp"], "%Y-%m-%dT%H:%M:%S.%f%z")
def stime(line):   # srv1's syslog stamp: no year, no zone; srv1 keeps America/Chicago
    m = re.match(r"([A-Z][a-z]{2} [ 0-9][0-9] [0-9:]{8}) ", line)
    y = datetime.now(timezone.utc).year
    return datetime.strptime(f"{y} {m.group(1)}", "%Y %b %d %H:%M:%S").replace(tzinfo=ZoneInfo("America/Chicago"))
Q = [("firewall", "first drop", R + "fw1/firewall.json", lambda l: '"DROP-IN ' in l and f'"src_ip": "{A}"' in l, jtime),
     ("firewall", "first SSH connection allowed", R + "fw1/firewall.json", lambda l: '"SSH-NEW ' in l and f'"src_ip": "{A}"' in l, jtime),
     ("suricata", "first IDS alert", R + "ids/suricata.json", lambda l: f'"src_ip":"{A}"' in l, jtime),
     ("auth", "first failed login", R + "srv1/auth.log", lambda l: "Failed password" in l and f" from {A} " in l, stime),
     ("auth", "first successful login", R + "srv1/auth.log", lambda l: "Accepted password" in l and f" from {A} " in l, stime)]
def first(path, match, when):
    try:
        ts = [when(l) for l in open(path) if match(l)]
    except OSError:
        return None
    return min(ts).astimezone(timezone.utc) if ts else None
t = [first(p, m, w) for _, _, p, m, w in Q]
seen = min(x for x in t if x)
open("/root/cases/SOC-1.md", "w").write(f"""# SOC-1: password guessing against srv1

attacker: {A}
first_seen: {seen.strftime('%Y-%m-%dT%H:%M:%SZ')}
""")
PY
cat /root/cases/SOC-1.md
