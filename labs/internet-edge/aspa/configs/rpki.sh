ip addr add 192.168.9.10/24 dev eth1
ip route replace default via 192.168.9.1
# What a validator (rpki-client, Routinator) would output after checking the signatures:
# validated ROA payloads (VRPs) and validated ASPA payloads, one JSON file.
mkdir -p /rpki
cat > /rpki/vrps.json <<'JSON'
{
  "roas": [
    {"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"}
  ],
  "aspas": [
    {"customer_asid": 65002, "providers": [0]},
    {"customer_asid": 65003, "providers": [65002]},
    {"customer_asid": 65010, "providers": [65001, 65002]}
  ]
}
JSON
# RTR server on the IANA rpki-rtr port 323, re-reading the file every 10 s
nohup stayrtr -cache /rpki/vrps.json -checktime=false -refresh 10 -bind :323 >/var/log/stayrtr.log 2>&1 &

# aspa-verify: the ASPA AS_PATH verification of draft-ietf-sidrops-aspa-verification-31 §5,
# done here because FRR 10.4 has no ASPA support. Reads the ASPA records from /rpki/vrps.json.
cat > /usr/local/bin/aspa-verify <<'PY'
#!/usr/bin/env python3
"""aspa-verify up|down AS AS ... : verify an AS_PATH as BGP shows it (neighbor first, origin last)."""
import json, sys
def load():
    spas = {}
    for a in json.load(open("/rpki/vrps.json")).get("aspas", []):
        spas.setdefault(int(a["customer_asid"]), set()).update(int(p) for p in a["providers"])
    for cas, s in spas.items():          # AS 0 only counts when it is the only entry
        if len(s) > 1: s.discard(0)
    return spas
def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("up", "down"):
        sys.exit("usage: aspa-verify up|down AS_PATH   e.g. aspa-verify up 65010 65002 65003\n"
                 "  up   = route from a customer or peer   down = route from a provider")
    direction, shown = sys.argv[1], [int(x) for x in sys.argv[2:]]
    spas = load()
    path = []
    for asn in reversed(shown):          # AS(1) is the origin; drop prepends
        if not path or path[-1] != asn: path.append(asn)
    n = len(path)
    def auth(x, y):
        if x not in spas: return "No Attestation"
        return "Provider+" if y in spas[x] else "Not Provider+"
    def names(x):
        if x not in spas: return "no ASPA record"
        return "providers " + (", ".join(map(str, sorted(spas[x]))) if spas[x] != {0} else "AS0 (none)")
    print("AS_PATH, origin first:", " ".join(map(str, path)), f"  (N={n})")
    up = [auth(path[i], path[i + 1]) for i in range(n - 1)]
    down = [auth(path[i + 1], path[i]) for i in range(n - 1)]
    for i in range(n - 1):
        print(f"  hop {i+1}: {path[i]} -> {path[i+1]}  up: {up[i]:<15} ({path[i]}: {names(path[i])})")
        if direction == "down":
            print(f"          {path[i+1]} -> {path[i]}  down: {down[i]:<13} ({path[i+1]}: {names(path[i+1])})")
    def first(lst, bad): return next((i + 1 for i, r in enumerate(lst) if r in bad), n)
    max_up, min_up = first(up, {"Not Provider+"}), first(up, {"Not Provider+", "No Attestation"})
    if direction == "up":
        max_dn = min_dn = 0
    else:
        def last(bad):
            j = max((i + 2 for i, r in enumerate(down) if r in bad), default=None)
            return n if j is None else n - j + 1
        max_dn, min_dn = last({"Not Provider+"}), last({"Not Provider+", "No Attestation"})
    print(f"  max_up_ramp={max_up} max_down_ramp={max_dn}   min_up_ramp={min_up} min_down_ramp={min_dn}")
    if n == 0 or max_up + max_dn < n: verdict = "Invalid"
    elif min_up + min_dn < n: verdict = "Unknown"
    else: verdict = "Valid"
    print(f"{'upstream' if direction == 'up' else 'downstream'} verification: {verdict}")
main()
PY
chmod +x /usr/local/bin/aspa-verify

# aspa-filters: turn every ASPA record into an FRR AS-path filter that enforces the upstream check
cat > /usr/local/bin/aspa-filters <<'PY'
#!/usr/bin/env python3
"""aspa-filters ROUTE-MAP ... : print vtysh config that drops upstream-Invalid paths."""
import json, sys
if len(sys.argv) < 2: sys.exit("usage: aspa-filters ROUTE-MAP [ROUTE-MAP ...]")
spas = {}
for a in json.load(open("/rpki/vrps.json")).get("aspas", []):
    spas.setdefault(int(a["customer_asid"]), set()).update(int(p) for p in a["providers"])
print("configure terminal")
for cas in sorted(spas):
    provs = sorted(p for p in spas[cas] if p != 0)
    name = f"ASPA-{cas}"
    print(f"! {cas} may only be sent up to: {', '.join(map(str, provs)) or 'nobody (AS0)'}")
    print(f"bgp as-path access-list {name} seq 5 deny ^{cas}_")
    for k, p in enumerate(provs):
        print(f"bgp as-path access-list {name} seq {10 + 5 * k} deny _{p}_{cas}_")
    print(f"bgp as-path access-list {name} seq 100 permit _{cas}_")
for rm in sys.argv[1:]:
    for k, cas in enumerate(sorted(spas)):
        print(f"route-map {rm} deny {k + 1}\n match as-path ASPA-{cas}\nexit")
print("end")
PY
chmod +x /usr/local/bin/aspa-filters
