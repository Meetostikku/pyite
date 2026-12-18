# Task 2: the finished get_intf.py
cat > /root/py/netconf/get_intf.py <<'PY'
# get_intf.py: read ethernet-1/2's configuration from srl1's running datastore over NETCONF
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

NS = {"i": "urn:nokia.com:srlinux:chassis:interfaces"}
FILTER = """
<interface xmlns="urn:nokia.com:srlinux:chassis:interfaces">
  <name>ethernet-1/2</name>
</interface>
"""

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    reply = m.get_config(source="running", filter=("subtree", FILTER))

intf = reply.data_ele.find("i:interface", NS)
name = intf.findtext("i:name", namespaces=NS)
state = intf.findtext("i:admin-state", namespaces=NS)
prefix = intf.findtext("i:subinterface/i:ipv4/i:address/i:ip-prefix", namespaces=NS)
print(name, state, prefix)
PY
