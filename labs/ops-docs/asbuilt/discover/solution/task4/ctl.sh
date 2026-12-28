# Task 4: each ops LAN host's MAC address on its eth1 in NetBox (a MAC address object, made the interface's primary),
# from ctl's neighbor table after one ping; sw1's FDB is read on sw1 only, to compare by eye
set -eu
echo "solution: Task 4, the ops LAN hosts' MAC addresses in NetBox"
nb-wait 60
. /root/docs/env
cat > /root/docs/ops-macs.py <<'EOF'
import json, os, subprocess
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
HOSTS = ["ctl", "git", "netbox", "pg", "valkey", "web1", "web2"]      # the ops LAN ports discovery can't confirm
for h in HOSTS:
    i = nb.dcim.interfaces.get(device=h, name="eth1")
    ip = str(next(iter(nb.ipam.ip_addresses.filter(interface_id=i.id))).address).split("/")[0]
    if h == "ctl":                                    # ctl's own port: its link, not its neighbor table
        mac = json.loads(subprocess.run(["ip", "-j", "link", "show", "eth1"], capture_output=True, text=True).stdout)[0]["address"]
    else:
        subprocess.run(["ping", "-c", "1", "-W", "1", ip], capture_output=True)
        mac = json.loads(subprocess.run(["ip", "-j", "neigh", "show", ip, "dev", "eth1"], capture_output=True, text=True).stdout)[0]["lladdr"]
    mac = mac.upper()
    m = next((x for x in nb.dcim.mac_addresses.filter(mac_address=mac) if x.assigned_object_id == i.id), None)
    if m is None:
        m = nb.dcim.mac_addresses.create({"mac_address": mac, "assigned_object_type": "dcim.interface",
                                          "assigned_object_id": i.id,
                                          "changelog_message": "ops/tracker#2: MAC from ctl's neighbor table, port from sw1's FDB"})
    i.update({"primary_mac_address": m.id})
    peer = dict(i)["link_peers"][0]
    print(f"{h} eth1  {ip:<13} {mac.lower()}  NetBox: {peer['device']['name']} {peer['name']}")
EOF
/opt/pyite/venv/bin/python3 /root/docs/ops-macs.py
