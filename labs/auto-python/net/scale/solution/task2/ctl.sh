# Task 2: the finished sessions.py
cat > /root/py/scale/sessions.py <<'PY'
# sessions.py: one Nornir task, run on every installed router at once: count its Established BGP sessions
import json
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

# the command that prints a router's BGP sessions as JSON, per Netmiko platform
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

installed = nr.filter(status="installed")
results = installed.run(task=bgp_sessions)
for name, multi in results.items():
    print(name, multi.result)
PY
