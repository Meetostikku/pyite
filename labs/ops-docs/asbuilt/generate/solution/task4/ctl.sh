# Task 4: the layer-3 view (OSPF adjacencies, BGP sessions) from the four routers' own JSON into site/l3.md and l3.svg
set -eu
echo "solution: Task 4, site/l3.md and l3.svg from FRR's JSON"
mkdir -p /root/docs/site
cat > /root/docs/l3.py <<'EOF'
import json, subprocess

ROUTERS = ["edge1", "edge2", "core1", "core2"]
OUT = "/root/docs/site"


def vtysh(router, cmd):
    out = subprocess.run(["ssh", "-n", router, f"vtysh -c '{cmd}'"], capture_output=True, text=True, check=True).stdout
    return json.loads(out or "{}")


name = {vtysh(r, "show ip ospf json")["routerId"]: r for r in ROUTERS}      # router ID -> hostname
ospf, bgp = [], []
for r in ROUTERS:
    for rid, adjs in vtysh(r, "show ip ospf neighbor json")["neighbors"].items():
        for a in adjs:
            ospf.append((r, a["ifaceName"].split(":")[0], name.get(rid, rid), a["ifaceAddress"], a["converged"]))
    for addr, p in vtysh(r, "show bgp summary json").get("ipv4Unicast", {}).get("peers", {}).items():
        kind = "iBGP" if p["remoteAs"] == p["localAs"] else "eBGP"
        bgp.append((r, p.get("hostname") or addr, addr, p["remoteAs"], kind, p["state"], f"{p['pfxRcd']} / {p['pfxSnt']}"))

md = ["# The routed network (layer 3)", "", "From the routers' own tables (FRR's JSON), not from NetBox.", "",
      "## OSPF adjacencies", "", "| Router | Interface | Neighbor | Neighbor's address | State |", "|---|---|---|---|---|"]
md += [f"| {' | '.join(map(str, row))} |" for row in sorted(ospf)]
md += ["", "## BGP sessions", "", "| Router | Peer | Peer address | Peer AS | Type | State | Prefixes in / out |",
       "|---|---|---|---|---|---|---|"]
md += [f"| {' | '.join(map(str, row))} |" for row in sorted(bgp)]
open(f"{OUT}/l3.md", "w").write("\n".join(md) + "\n")

dot, seen = ['graph l3 {', '  label="Copperleaf: the routed network"; node [shape=box];'], set()
for r, i, n, _, _ in ospf:                               # each adjacency is seen from both ends: draw it once
    if frozenset((r, n)) not in seen:
        seen.add(frozenset((r, n)))
        dot.append(f'  "{r}" -- "{n}" [label="OSPF"];')
for r, n, _, asn, kind, _, _ in bgp:
    if frozenset((r, n, "bgp")) not in seen:
        seen.add(frozenset((r, n, "bgp")))
        dot.append(f'  "{r}" -- "{n}" [label="{kind} AS {asn}", style="dashed"];')
open(f"{OUT}/l3.dot", "w").write("\n".join(dot + ["}"]) + "\n")
subprocess.run(["dot", "-Tsvg", f"{OUT}/l3.dot", "-o", f"{OUT}/l3.svg"], check=True)
print(f"l3.py: {len(ospf)} OSPF adjacencies, {len(bgp)} BGP sessions -> {OUT}/l3.md, l3.svg")
EOF
/opt/pyite/venv/bin/python3 /root/docs/l3.py
