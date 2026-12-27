# Task 3: the finished report.py
cat > /root/py/scale/report.py <<'PY'
# report.py: run the BGP task on every router in the inventory and report each one, failed ones included
import json
import sys
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

COMMANDS = {
    "linux": 'vtysh -c "show bgp summary json"',
    "nokia_srl": "info from state network-instance default protocols bgp neighbor * session-state | as json",
}


def session_states(platform, text):
    """Turn one router's JSON output into a list of session states, in lower case."""
    data = json.loads(text)
    if platform == "linux":
        return [peer["state"].lower() for peer in data["ipv4Unicast"]["peers"].values()]
    return [n["session-state"] for n in data["neighbor"]]


def bgp_sessions(task):
    """The task Nornir runs on each host: read its sessions and say how many are up."""
    reply = task.run(task=netmiko_send_command, command_string=COMMANDS[task.host.platform])
    states = session_states(task.host.platform, reply.result)
    return f"{states.count('established')} of {len(states)} BGP sessions Established"


nr = InitNornir(config_file="/root/py/scale/config.yaml")
with open("/root/py/secrets.json") as f:
    secrets = json.load(f)
for host in nr.inventory.hosts.values():
    host.password = secrets["frr" if host.platform == "linux" else "srlinux"]["password"]

results = nr.run(task=bgp_sessions)
lines = []
for name, multi in results.items():
    if multi.failed:
        errors = [r.exception for r in multi if r.exception]
        lines.append(f"{name} FAILED {type(errors[-1]).__name__}")   # the innermost failure
    else:
        lines.append(f"{name} OK {multi.result}")

with open("/root/py/scale/report.txt", "w") as out:
    out.write("\n".join(lines) + "\n")
print("\n".join(lines))
print(f"{len(results) - len(results.failed_hosts)} of {len(results)} hosts OK")
sys.exit(1 if results.failed else 0)
PY
cd /root/py/scale && python3 report.py >/dev/null || true
