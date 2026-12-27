# Task 3: the finished report.py
cat > /root/py/basics/report.py <<'PY'
# report.py: check every router in routers.json and write a report file
import json


def check_router(router):
    """Return one report line about one router."""
    name = router["name"]
    peers = router["peers"]
    if router["status"] != "installed":
        return f"{name} SKIP status is {router['status']}"
    elif len(peers) < 2:
        return f"{name} WARN only {len(peers)} BGP peer"
    else:
        return f"{name} OK {len(peers)} BGP peers: {', '.join(peers)}"


with open("/root/py/routers.json") as f:
    data = json.load(f)

lines = []
for router in data["routers"]:
    lines.append(check_router(router))

with open("/root/py/basics/report.txt", "w") as out:
    for line in lines:
        out.write(line + "\n")

print("wrote", len(lines), "lines to report.txt")
PY
cd /root/py/basics && python3 report.py
