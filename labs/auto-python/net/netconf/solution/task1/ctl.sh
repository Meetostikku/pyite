# Task 1: the finished caps.py
cat > /root/py/netconf/caps.py <<'PY'
# caps.py: open a NETCONF session to srl1 and read what its hello offers
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    caps = list(m.server_capabilities)
    print("session", m.session_id, "- srl1 offers", len(caps), "capabilities")
    print("candidate:", "yes" if ":candidate" in m.server_capabilities else "no")
    print("base 1.1:", "yes" if ":base:1.1" in m.server_capabilities else "no")
PY
