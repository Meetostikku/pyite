# Task 3: the finished set_desc.py
cat > /root/py/netconf/set_desc.py <<'PY'
# set_desc.py: set ethernet-1/2's description on srl1's candidate datastore, then commit it to running
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

CONFIG = """
<config xmlns="urn:ietf:params:xml:ns:netconf:base:1.0">
  <interface xmlns="urn:nokia.com:srlinux:chassis:interfaces">
    <name>ethernet-1/2</name>
    <description>to r2 (set over NETCONF)</description>
  </interface>
</config>
"""

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    with m.locked(target="candidate"):
        reply = m.edit_config(target="candidate", config=CONFIG)
        print("edit-config:", "ok" if reply.ok else reply.errors)
        reply = m.commit()
        print("commit:", "ok" if reply.ok else reply.errors)
PY
cd /root/py/netconf && python3 set_desc.py
