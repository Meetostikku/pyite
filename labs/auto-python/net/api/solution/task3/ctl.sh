# Task 3: srl_bgp.py with its errors handled
cat > /root/py/api/srl_bgp.py <<'PY'
# srl_bgp.py: read srl1's BGP sessions over JSON-RPC, and fail cleanly when the API call goes wrong
import json
import os
import sys
import requests

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]
host = os.environ.get("SRL_HOST", "192.168.0.3")
password = os.environ.get("SRL_PASSWORD", login["password"])
PATH = "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=*]"


def get_state(path):
    """Return the state at path on srl1, or stop the script with a one-line error."""
    request = {"jsonrpc": "2.0", "id": 1, "method": "get",
               "params": {"commands": [{"path": path, "datastore": "state"}]}}
    try:
        reply = requests.post(f"http://{host}/jsonrpc", json=request,
                              auth=(login["username"], password), timeout=5)
    except requests.exceptions.RequestException as err:
        sys.exit(f"error: cannot reach {host}: {type(err).__name__}")
    if reply.status_code != 200:
        sys.exit(f"error: {host} answered HTTP {reply.status_code} {reply.reason}")
    answer = reply.json()
    if "error" in answer:
        sys.exit(f"error: {host} refused the request: {answer['error']['message']}")
    return answer["result"][0]


state = get_state(os.environ.get("SRL_PATH", PATH))
for n in state["neighbor"]:
    print("srl1", n["peer-address"], "AS" + str(n["peer-as"]), n["session-state"])
PY
