# Task 1: state.py reads every router's state over SSH with Nornir; take the snapshot from before the change
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cat > /root/ntest/state.py <<'PY'
"""state.py: what each router is doing right now, read over SSH with Nornir, as plain data a test can compare.

  python3 state.py before                 production's state, saved as snapshots/before.json
  python3 state.py before --target twin   the twin's, keyed by the NetBox device each twin router copies
"""
import argparse
import json
from pathlib import Path

from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

MGMT = ("eth0", "eth1")      # management ports: not part of the network under test
SHOW = {                      # one FRR command per kind of state, each with JSON output
    "interfaces": "show interface json",
    "ospf": "show ip ospf neighbor json",
    "bgp": "show bgp ipv4 unicast summary json",
    "routes": "show ip route json",
}


def route_text(route):
    """One route as a short line: how it was learned, and where it points (BGP: the BGP next hop)."""
    hops = sorted((h.get("ip", "") + " " + h.get("interfaceName", "")).strip()
                  for h in route["nexthops"] if not h.get("resolver"))
    return route["protocol"] + " " + ", ".join(hops)


def link_state(iface):
    """up, down (no carrier), or admin down (shut down in the configuration)."""
    if iface.get("administrativeStatus") == "down":
        return "admin down"
    return iface.get("operationalStatus", "down")


def read(task):
    """Nornir task: run the four show commands on one router and keep only what describes its state."""
    raw = {}
    for name, command in SHOW.items():
        reply = task.run(task=netmiko_send_command, command_string=f"vtysh -c '{command}'")
        raw[name] = json.loads(reply.result)
    return {
        "interfaces": {name: link_state(i) for name, i in raw["interfaces"].items() if name not in MGMT},
        "ospf": {rid: n[0]["nbrState"].split("/")[0] + " " + n[0]["ifaceName"].split(":")[0]
                 for rid, n in raw["ospf"]["neighbors"].items()},
        "bgp": {peer: p["state"] for peer, p in raw["bgp"].get("peers", {}).items()},
        "routes": {prefix: route_text(r) for prefix, routes in raw["routes"].items() for r in routes
                   if r.get("selected") and r["protocol"] not in ("local", "kernel")
                   and not any(h.get("interfaceName") in MGMT for h in r["nexthops"])},
    }


def collect(target="prod"):
    """Every router of one network (prod or twin), keyed by the NetBox device it is or copies."""
    nr = InitNornir(config_file="/root/ntest/nornir/config.yaml")
    routers = nr.filter(filter_func=lambda h: h.has_parent_group(target))
    results = routers.run(task=read)
    if results.failed:
        raise RuntimeError("could not read " + ", ".join(f"{h} ({m.exception!r})" for h, m in results.failed_hosts.items()))
    return {nr.inventory.hosts[h]["device"]: multi.result for h, multi in sorted(results.items())}


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("name", help="the snapshot's name: snapshots/NAME.json")
    ap.add_argument("--target", choices=["prod", "twin"], default="prod")
    a = ap.parse_args()
    path = Path("/root/ntest/snapshots") / f"{a.name}.json"
    path.write_text(json.dumps(collect(a.target), indent=2, sort_keys=True) + "\n")
    print(f"{path}: " + ", ".join(f"{r} {len(s['routes'])} routes" for r, s in json.loads(path.read_text()).items()))
PY
cd /root/ntest
# right after the lab starts the routers may still be bringing up SSH and their sessions: wait, then read
for i in $(seq 1 40); do ntest-settle prod --up && python3 state.py check >/dev/null 2>&1 && break; sleep 3; done
[ -f snapshots/before.json ] || python3 state.py before
}
solution </dev/null
