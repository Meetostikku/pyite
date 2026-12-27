# ctl: the automation host. Python and its libraries are in the image; this script gives ctl its
# address on the management LAN, the SSH key the routers trust, and the team's three scripts.
ip link set eth1 mtu 1500
ip addr add 192.168.0.10/24 dev eth1
# the rest of the company network (10.0.0.0/8) is reached through r1
ip route add 10.0.0.0/8 via 192.168.0.1

# a test key pair for this lab only: the account netops on r1 and r2 trusts its public half
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBfGTRiqouLY1/r9/7Hyzo3rxfuzzy6IkeU6aDMwqKjxgAAAJCvGMlTrxjJ
UwAAAAtzc2gtZWQyNTUxOQAAACBfGTRiqouLY1/r9/7Hyzo3rxfuzzy6IkeU6aDMwqKjxg
AAAEDtIhugO4CxSu2oNcXRauUu5MwsQTCLy2Y3p5iAotAOrV8ZNGKqi4tjX+v3/sfLOjev
F+7PPLoiR5TpoMzCoqPGAAAACm5ldG9wc0BjdGwBAgM=
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF8ZNGKqi4tjX+v3/sfLOjevF+7PPLoiR5TpoMzCoqPG netops@ctl' > /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host 192.168.0.* 10.*
  User netops
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# --- ticket 1: the site report
mkdir -p /root/netops/site-report
cat > /root/netops/site-report/devices.yml <<'YAML'
# devices.yml: every device the network team looks after, for the support contract.
# country: where the device is installed (ISO 3166 two-letter code)
# building: the landlord's four-digit building code, printed on the badge readers
devices:
  - name: r1
    host: 192.168.0.1
    country: SE
    building: 0112
  - name: r2
    host: 192.168.0.2
    country: NO
    building: 0090
  - name: srl1
    host: 192.168.0.3
    country: DK
    building: 1201
YAML
cat > /root/netops/site-report/site_report.py <<'PY'
"""site_report.py: the monthly site report for the support contract.

Reads devices.yml, groups the devices by country, and writes report.txt.
"""
import yaml

with open("devices.yml") as f:
    inventory = yaml.safe_load(f)

devices = inventory["devices"]

by_country = {}
for device in devices:
    by_country.setdefault(device["country"], []).append(device)

lines = [f"Site report: {len(devices)} devices"]
for country, members in by_country.items():
    lines.append(f"{country}")
    for device in members:
        lines.append(f"  {device['name']:<5} building {device['building']}  {device['host']}")

with open("report.txt", "w") as f:
    f.write("\n".join(lines) + "\n")
print(f"wrote report.txt: {len(by_country)} countries, {len(devices)} devices")
PY

# --- ticket 2: the morning BGP report
mkdir -p /root/netops/bgp-report
cat > /root/netops/bgp-report/routers.json <<'JSON'
[
  {"name": "r1", "host": "192.168.0.1"},
  {"name": "r3", "host": "10.20.0.1"},
  {"name": "r2", "host": "192.168.0.2"}
]
JSON
cat > /root/netops/bgp-report/bgp_report.py <<'PY'
"""bgp_report.py: the morning BGP report.

Logs in to each router in routers.json over SSH, reads its BGP neighbors as JSON
and prints one line per neighbor. A router it can't reach gets one line saying so.
"""
import json

from netmiko import ConnectHandler
from netmiko.exceptions import NetmikoAuthenticationException, NetmikoTimeoutException


def bgp_peers(host):
    """Return {neighbor address: state} for the router at host."""
    device = {
        "device_type": "linux",
        "host": host,
        "username": "netops",
        "use_keys": True,
        "key_file": "/root/.ssh/id_ed25519",
        "conn_timeout": 3000,  # wait 3 s for a router to answer
    }
    with ConnectHandler(**device) as conn:
        output = conn.send_command('vtysh -c "show bgp summary json"')
    summary = json.loads(output)
    peers = summary["ipv4Unicast"]["peers"]
    return {address: peer["state"] for address, peer in peers.items()}


with open("routers.json") as f:
    routers = json.load(f)

for router in routers:
    try:
        peers = bgp_peers(router["host"])
    except (NetmikoTimeoutException, NetmikoAuthenticationException, OSError) as error:
        print(f"{router['name']}: unreachable ({type(error).__name__})")
        continue
    for address, state in sorted(peers.items()):
        print(f"{router['name']}: neighbor {address} {state}")
PY

# --- ticket 3: interface descriptions on srl1, over its JSON-RPC API
mkdir -p /root/netops/descriptions
cat > /root/netops/descriptions/descriptions.json <<'JSON'
{
  "ethernet-1/1": "management LAN, to sw1",
  "ethernet-1/2": "reserved: r3 uplink",
  "e1-3": "spare"
}
JSON
cat > /root/netops/descriptions/set_descriptions.py <<'PY'
"""set_descriptions.py: sets interface descriptions on srl1 over its JSON-RPC API.

Usage: python3 set_descriptions.py [FILE]   (FILE defaults to descriptions.json)
FILE maps an interface name to its description.
"""
import json
import sys

import requests

URL = "http://192.168.0.3/jsonrpc"
AUTH = ("admin", "NokiaSrl1!")  # the lab's SR Linux admin account

path = sys.argv[1] if len(sys.argv) > 1 else "descriptions.json"
with open(path) as f:
    wanted = json.load(f)

commands = []
for name, text in wanted.items():
    commands.append({
        "action": "update",
        "path": f"/interface[name={name}]/description",
        "value": text,
    })

request = {"jsonrpc": "2.0", "id": 1, "method": "set", "params": {"commands": commands}}
reply = requests.post(URL, json=request, auth=AUTH, timeout=10)

if reply.status_code == 200:
    print(f"done: {len(commands)} descriptions sent to srl1 (HTTP {reply.status_code})")
else:
    print(f"failed: HTTP {reply.status_code}")
    sys.exit(1)
PY
