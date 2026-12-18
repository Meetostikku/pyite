# Task 3: the finished bgp_check.py
cat > /root/py/ssh/bgp_check.py <<'PY'
# bgp_check.py: compare every FRR router's BGP sessions with routers.json; exit 1 if any is not Established
import json
import sys
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)
with open("/root/py/routers.json") as f:
    routers = json.load(f)["routers"]


def sessions(address):
    """Log in to one FRR router and return its BGP peers: {peer address: details}."""
    with ConnectHandler(device_type="linux", host=address,
                        username=secrets["frr"]["username"],
                        password=secrets["frr"]["password"]) as conn:
        text = conn.send_command('vtysh -c "show bgp summary json"')
    return json.loads(text)["ipv4Unicast"]["peers"]


problems = 0
for router in routers:
    if router["platform"] != "frr" or router["status"] != "installed":
        continue
    peers = sessions(router["mgmt_ip"])
    up = [info["desc"] for info in peers.values() if info["state"] == "Established"]
    for expected in router["peers"]:
        if expected not in up:
            print(f"FAIL {router['name']}: session to {expected} is not Established")
            problems += 1
    print(f"{router['name']}: {len(up)} of {len(router['peers'])} expected sessions Established")

if problems:
    sys.exit(1)
print("all expected sessions are Established")
PY
