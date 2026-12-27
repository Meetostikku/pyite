# Ticket 1: the missing intent (every site LAN routed everywhere), shown failing, then the fix in NetBox
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
ntest-wait
cd /root/ntest
cat > gen_intents.py <<'PY'
"""gen_intents.py: turn NetBox's design into the intents the network must meet, written to tests/intents.yaml.

Each intent is one sentence the network must make true, with the data to check it:
  links       every cable between two routers: both interfaces up
  ospf        on each end of every cable: the router on the other end is an OSPF neighbor, Full
  bgp         every router: an Established iBGP session to every other router's loopback
  loopbacks   every router: every other router's loopback answers a ping
  lans        every router: a BGP route to every other router's site LAN (the networks on its lan0), via that
              router's loopback
"""
import ipaddress
import os
from itertools import permutations
from pathlib import Path

import pynetbox
import yaml

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
routers = {d.name: d for d in nb.dcim.devices.filter(role=["core-router", "edge-router"], status="active")}
loopback = {ip.assigned_object.device.name: ip.address.split("/")[0]
            for ip in nb.ipam.ip_addresses.filter(device=list(routers), interface="lo")
            if ip.address.endswith("/32")}

links = []
for cable in nb.dcim.cables.filter(device=list(routers), status="connected"):
    a, b = cable.a_terminations[0], cable.b_terminations[0]
    if a.device.name in routers and b.device.name in routers:
        links.append({"a": a.device.name, "a_if": a.name, "b": b.device.name, "b_if": b.name})
links.sort(key=lambda l: (l["a"], l["a_if"]))

ospf = []
for l in links:
    ospf.append({"router": l["a"], "interface": l["a_if"], "neighbor": l["b"], "neighbor_id": loopback[l["b"]]})
    ospf.append({"router": l["b"], "interface": l["b_if"], "neighbor": l["a"], "neighbor_id": loopback[l["a"]]})

pairs = list(permutations(sorted(loopback), 2))          # every (router, other router), both ways round
bgp = [{"router": r, "peer": p, "address": loopback[p]}
       for r, p in pairs if "bgp" in routers[r].config_context and "bgp" in routers[p].config_context]
loopbacks = [{"router": r, "target": t, "address": loopback[t], "source": loopback[r]} for r, t in pairs]

lan_nets = {}
for ip in nb.ipam.ip_addresses.filter(device=list(routers), interface="lan0"):
    lan_nets.setdefault(ip.assigned_object.device.name, []).append(str(ipaddress.ip_interface(ip.address).network))
lans = [{"router": r, "network": n, "owner": t, "next_hop": loopback[t]}
        for r, t in pairs for n in sorted(lan_nets.get(t, []))]

intents = {"links": links, "ospf": ospf, "bgp": bgp, "loopbacks": loopbacks, "lans": lans}
out = Path("/root/ntest/tests/intents.yaml")
out.write_text("# written by gen_intents.py from NetBox: run it again, don't edit this\n" +
               yaml.safe_dump(intents, sort_keys=False))
print(f"{out}: " + ", ".join(f"{len(v)} {k}" for k, v in intents.items()))
PY
cat > tests/test_lans.py <<'PY'
"""test_lans.py: every site LAN NetBox records is routed to every other router, by BGP, via the router it is behind.

  pytest tests/test_lans.py
"""
from pathlib import Path

import pytest
import yaml

from state import collect

INTENTS = yaml.safe_load((Path(__file__).parent / "intents.yaml").read_text())


@pytest.fixture(scope="module")
def state(request):
    return collect(request.config.getoption("--target"))


@pytest.mark.parametrize("lan", INTENTS.get("lans", []), ids=lambda l: f"{l['router']}->{l['network']}")
def test_lan_routed(state, lan):
    seen = state[lan["router"]]["routes"].get(lan["network"], "no route")
    assert seen == f"bgp {lan['next_hop']}", \
        f"{lan['router']} to {lan['owner']}'s LAN {lan['network']}: {seen} (expected bgp {lan['next_hop']})"
PY
python3 gen_intents.py
# the new test, run on the network as the ticket found it: it must fail (keep the first report)
[ -f reports/ticket1-before.xml ] || pytest -q --tb=line tests/test_lans.py --junitxml=reports/ticket1-before.xml
# r3 announces nothing: its export list in NetBox (CHG-0480) names 172.16.30.0/24, not its LAN 172.16.3.0/24
cat > changes/CHG-0481.yaml <<'YAML'
id: CHG-0481
title: "r3: export list names the telemetry LAN (fixes CHG-0480)"
requested_by: incident, North Works SCADA to South Reservoir telemetry
netbox:
  - {device: r3, context: bgp.export, value: [172.16.3.0/24]}
expect:
  - r1 routes 172.16.3.0/24
  - r2 routes 172.16.3.0/24
YAML
python3 change.py CHG-0481
ntest-settle prod --up
pytest -q tests/test_lans.py --junitxml=reports/ticket1-after.xml
true
}
solution </dev/null
