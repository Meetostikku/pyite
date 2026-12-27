# Task 1: the finished srl_version.py
cat > /root/py/api/srl_version.py <<'PY'
# srl_version.py: ask srl1's JSON-RPC API which software version it runs
import json
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

request = {
    "jsonrpc": "2.0",
    "id": 1,
    "method": "get",
    "params": {"commands": [{"path": "/system/information/version", "datastore": "state"}]},
}
reply = requests.post("http://192.168.0.3/jsonrpc", json=request,
                      auth=(login["username"], login["password"]), timeout=5)
print("HTTP status", reply.status_code)
answer = reply.json()
print("srl1 runs", answer["result"][0])
PY
