# Task 2: the finished inventory.py
cat > /root/py/basics/inventory.py <<'PY'
# inventory.py: read the routers file and print one line per router
import json

with open("/root/py/routers.json") as f:
    data = json.load(f)

for router in data["routers"]:
    print(router["name"], router["mgmt_ip"], router["platform"])
PY
