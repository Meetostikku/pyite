# Task 2: the finished peers.py
cat > /root/py/ssh/peers.py <<'PY'
# peers.py: read the BGP sessions of r1 and r2 as JSON and print one line per session
import json
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)

for name, address in [("r1", "192.168.0.1"), ("r2", "192.168.0.2")]:
    with ConnectHandler(device_type="linux", host=address,
                        username=secrets["frr"]["username"],
                        password=secrets["frr"]["password"]) as conn:
        text = conn.send_command('vtysh -c "show bgp summary json"')
    summary = json.loads(text)
    for peer, info in summary["ipv4Unicast"]["peers"].items():
        print(name, peer, info["desc"], info["state"], info["pfxRcd"])
PY
