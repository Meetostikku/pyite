# Task 2: the finished srl_bgp.py
cat > /root/py/api/srl_bgp.py <<'PY'
# srl_bgp.py: read srl1's BGP sessions over JSON-RPC
import json
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]
PATH = "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=*]"

request = {"jsonrpc": "2.0", "id": 1, "method": "get",
           "params": {"commands": [{"path": PATH, "datastore": "state"}]}}
reply = requests.post("http://192.168.0.3/jsonrpc", json=request,
                      auth=(login["username"], login["password"]), timeout=5)
state = reply.json()["result"][0]
for n in state["neighbor"]:
    print("srl1", n["peer-address"], "AS" + str(n["peer-as"]), n["session-state"])
PY
