# Task 1: new_link.py takes the next free /31 for the r2–r3 link from NetBox, and an address from it for each end
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
mkdir -p /root/sot/ipam
cat > /root/sot/ipam/new_link.py <<'PY'
#!/usr/bin/env python3
"""new_link.py: give the r2–r3 link its /31 and both its addresses, all chosen by NetBox. Safe to run again."""
import os

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
LINK = "r2-r3 link"
ENDS = [("r2", "eth3"), ("r3", "eth3")]

# 1. the link's prefix: the one already recorded for it, or the next free /31 in the links container
link = nb.ipam.prefixes.get(description=LINK)
if link:
    print("exists  prefix", link.prefix)
else:
    container = nb.ipam.prefixes.get(prefix="10.0.0.0/24")
    link = container.available_prefixes.create({"prefix_length": 31, "status": "active", "description": LINK})
    print("created prefix", link.prefix)

# 2. each end: its address in that prefix, or the next free one
for device, ifname in ENDS:
    iface = nb.dcim.interfaces.get(device=device, name=ifname)
    have = nb.ipam.ip_addresses.get(interface_id=iface.id, parent=link.prefix)
    if have:
        print("exists  address", have.address, "on", device, ifname)
    else:
        ip = link.available_ips.create({"status": "active", "assigned_object_type": "dcim.interface",
                                        "assigned_object_id": iface.id})
        print("created address", ip.address, "on", device, ifname)
PY
cd /root/sot/ipam && python3 new_link.py
