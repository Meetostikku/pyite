# Task 1: drift.py compares each router's addresses in NetBox with the ones it really has, and saves the report
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
mkdir -p /root/sot/reconcile && cd /root/sot/reconcile
cat > drift.py <<'PY'
#!/usr/bin/env python3
"""drift.py: for every active router in NetBox, compare the IPv4 addresses NetBox records with the ones the router has.

NetBox is the intended state; the router, read over SSH with `ip -j addr`, is the actual state. eth0 (the lab's own
management network) and 127.0.0.0/8 are left out: NetBox doesn't describe them.
"""
import json
import os
import subprocess

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])


def intended(device):
    """{(interface, address)} recorded in NetBox for this device."""
    return {(ip.assigned_object.name, ip.address) for ip in nb.ipam.ip_addresses.filter(device=device.name)}


def actual(host):
    """{(interface, address)} configured on the router, read over SSH."""
    out = subprocess.run(["ssh", host, "ip", "-j", "addr", "show"], capture_output=True, text=True, timeout=30,
                         check=True).stdout
    found = set()
    for link in json.loads(out):
        if link["ifname"] == "eth0":
            continue
        for a in link.get("addr_info", []):
            if a["family"] == "inet" and not a["local"].startswith("127."):
                found.add((link["ifname"], f"{a['local']}/{a['prefixlen']}"))
    return found


drift = 0
for device in nb.dcim.devices.filter(status="active", has_primary_ip=True):
    host = device.primary_ip4.address.split("/")[0]
    want, have = intended(device), actual(host)
    for ifname, address in sorted(have - want):
        print(f"{device.name} {ifname} {address}: on the router, not in NetBox")
        drift += 1
    for ifname, address in sorted(want - have):
        print(f"{device.name} {ifname} {address}: in NetBox, not on the router")
        drift += 1
print(f"{drift} difference(s)" if drift else "no drift: NetBox and the routers agree")
PY
python3 drift.py | tee report-1.txt
