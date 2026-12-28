# Task 3: add_r1.py looks before it creates, so it can run any number of times
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cat > /root/sot/model/add_r1.py <<'PY'
#!/usr/bin/env python3
"""add_r1.py: give r1 its interfaces and its two addresses in NetBox. Safe to run again: it looks first."""
import os

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
r1 = nb.dcim.devices.get(name="r1")

INTERFACES = [
    {"name": "lo", "type": "virtual", "description": "loopback, OSPF router ID"},
    {"name": "eth1", "type": "1000base-t", "mgmt_only": True, "description": "management, to sw1"},
    {"name": "eth2", "type": "1000base-t"},
    {"name": "eth3", "type": "1000base-t"},
]
ADDRESSES = [("eth1", "192.168.0.1/24"), ("lo", "10.255.0.1/32")]

for i in INTERFACES:
    if nb.dcim.interfaces.get(device_id=r1.id, name=i["name"]):
        print("exists  interface", i["name"])
    else:
        nb.dcim.interfaces.create(device=r1.id, **i)
        print("created interface", i["name"])

for ifname, address in ADDRESSES:
    iface = nb.dcim.interfaces.get(device_id=r1.id, name=ifname)
    ip = nb.ipam.ip_addresses.get(address=address)
    if ip:
        print("exists  address", address)
    else:
        ip = nb.ipam.ip_addresses.create(address=address, status="active",
                                         assigned_object_type="dcim.interface", assigned_object_id=iface.id)
        print("created address", address, "on", ifname)
    if ifname == "eth1" and (r1.primary_ip4 is None or r1.primary_ip4.id != ip.id):
        r1.primary_ip4 = ip.id
        r1.save()
        print("primary IPv4 of r1:", address)
PY
cd /root/sot/model && python3 add_r1.py && python3 add_r1.py
