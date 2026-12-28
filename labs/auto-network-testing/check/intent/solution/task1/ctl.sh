# Task 1: gen_intents.py turns NetBox's design into intents.yaml
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
ntest-wait
cat > /root/ntest/gen_intents.py <<'PY'
"""gen_intents.py: turn NetBox's design into the intents the network must meet, written to tests/intents.yaml.

Each intent is one sentence the network must make true, with the data to check it:
  links       every cable between two routers: both interfaces up
  ospf        on each end of every cable: the router on the other end is an OSPF neighbor, Full
  bgp         every router: an Established iBGP session to every other router's loopback
  loopbacks   every router: every other router's loopback answers a ping
"""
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

intents = {"links": links, "ospf": ospf, "bgp": bgp, "loopbacks": loopbacks}
out = Path("/root/ntest/tests/intents.yaml")
out.write_text("# written by gen_intents.py from NetBox: run it again, don't edit this\n" +
               yaml.safe_dump(intents, sort_keys=False))
print(f"{out}: " + ", ".join(f"{len(v)} {k}" for k, v in intents.items()))
PY
cd /root/ntest && python3 gen_intents.py
}
solution </dev/null
