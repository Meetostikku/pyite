#!/bin/bash
# ctl: the controller. Python with Nornir, pytest and pynetbox is in the image (pyite/auto); this script gives ctl
# its address, the SSH key the routers trust, the NetBox login, Kestrel Water's design in NetBox as it stands
# after this week's changes, and the team's tools and test suites as the ntest-check series left them, in /root/ntest.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

# --- SSH to the routers: a test key pair for this lab only (netops on r1-r3 trusts its public half)
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACA5jifSPlx19iN7y/ZhfKFjKnzIP1jQwbsBiZMqgp698QAAAJgHKQNlBykD
ZQAAAAtzc2gtZWQyNTUxOQAAACA5jifSPlx19iN7y/ZhfKFjKnzIP1jQwbsBiZMqgp698Q
AAAEC9AVjgOAtihSraun7zYdQ7F+Nlcdx0FFWLPB8eWq33dTmOJ9I+XHX2I3vL9mF8oWMq
fMg/WNDBuwGJkyqCnr3xAAAAEW5ldG9wc0Bjb250cm9sbGVyAQIDBA==
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
cat > /root/.ssh/config <<'CONF'
Host 192.168.0.*
  User netops
  IdentityFile /root/.ssh/id_ed25519
  StrictHostKeyChecking accept-new
  BatchMode yes
  ConnectTimeout 5
  LogLevel ERROR
CONF

mkdir -p /root/ntest/deploy /root/ntest/changes /root/ntest/nornir /root/ntest/tests /root/ntest/snapshots /root/ntest/reports
# --- NetBox: where it is and the API token, kept out of every script. A test token for this lab only (the
# superuser admin's, made when pyite/netbox-db's database was built). The web login is admin / netbox-lab-pw.
cat > /root/ntest/netbox.env <<'ENV'
# NetBox's address and an API token, read by the deploy tools, the change tool and the tests
export NETBOX_URL=http://netbox
export NETBOX_TOKEN=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
export PATH=/opt/pyite/venv/bin:$PATH
ENV
chmod 600 /root/ntest/netbox.env
grep -q ntest/netbox.env /root/.bashrc 2>/dev/null || echo '. /root/ntest/netbox.env' >> /root/.bashrc
# secrets the router configurations need, kept out of NetBox and out of every change record. Lab-only test value.
cat > /root/ntest/deploy/secrets.yaml <<'YAML'
ospf_md5_key: kestrel-lab-ospf
YAML
chmod 600 /root/ntest/deploy/secrets.yaml

# --- ntest-seed: record Kestrel Water's network in NetBox (the database starts empty at every lab start)
mkdir -p /usr/local/lib/ntest
cat > /usr/local/lib/ntest/seed.py <<'PY'
#!/usr/bin/env python3
"""Record Kestrel Water's network (r1-r3) in NetBox as it stands after this week's changes (changes/LOG.txt).
Safe to run again: it looks before it creates."""
import time

import pynetbox
import requests

URL, TOKEN = "http://netbox", "nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq"
for _ in range(150):
    try:
        if requests.get(URL + "/api/status/", headers={"Authorization": "Bearer " + TOKEN}, timeout=3).ok:
            break
    except requests.RequestException:
        pass
    time.sleep(2)
nb = pynetbox.api(URL, token=TOKEN)


def ensure(ep, lookup, **fields):
    return ep.get(**lookup) or ep.create(**lookup, **fields)


maker = ensure(nb.dcim.manufacturers, {"slug": "frrouting"}, name="FRRouting")
dtype = ensure(nb.dcim.device_types, {"slug": "frr-router"}, model="FRR router", manufacturer=maker.id)
platform = ensure(nb.dcim.platforms, {"slug": "frr"}, name="FRR", manufacturer=maker.id)
core = ensure(nb.dcim.device_roles, {"slug": "core-router"}, name="Core router", color="3f51b5")
edge = ensure(nb.dcim.device_roles, {"slug": "edge-router"}, name="Edge router", color="ff9800")
north = ensure(nb.dcim.sites, {"slug": "north-works"}, name="North Works", status="active")
south = ensure(nb.dcim.sites, {"slug": "south-reservoir"}, name="South Reservoir", status="active")
for p, status, desc in [("192.168.0.0/24", "active", "lab LAN: management"),
                        ("10.0.0.0/24", "container", "router links, one /31 each"),
                        ("10.255.0.0/24", "container", "router loopbacks, one /32 each"),
                        ("10.0.0.0/31", "active", "r1-r2 link"), ("10.0.0.2/31", "active", "r1-r3 link"),
                        ("10.0.0.4/31", "active", "r2-r3 link"),
                        ("172.16.1.0/24", "active", "North Works plant LAN, behind r1"),
                        ("172.16.2.0/24", "active", "North Works SCADA LAN, behind r2"),
                        ("172.16.3.0/24", "active", "South Reservoir telemetry LAN, behind r3")]:
    ensure(nb.ipam.prefixes, {"prefix": p}, status=status, description=desc)
# the routing design every router shares: one OSPF area, one iBGP autonomous system (a config context)
ctx = nb.extras.config_contexts.get(name="kestrel-routing")
if not ctx:
    nb.extras.config_contexts.create(name="kestrel-routing", weight=1000, roles=[core.id, edge.id],
                                     description="Kestrel Water's routing design",
                                     data={"ospf": {"area": "0.0.0.0"}, "bgp": {"asn": 65000}})

ROUTERS = {"r1": (north, core, "offline"), "r2": (north, core, "active"), "r3": (south, edge, "active")}
LOCAL = {  # each device's own context data, merged over kestrel-routing (CHG-0476, CHG-0480)
    "r1": {"ospf": {"auth": {"eth3": "md5"}}, "bgp": {"export": ["172.16.1.0/24"]}},
    "r2": {"bgp": {"export": ["172.16.2.0/24"]}},
    "r3": {"ospf": {"auth": {"eth2": "md5"}}, "bgp": {"export": ["172.16.30.0/24"]}},
}
IFACES = {  # device: [(interface, address or None, description)]
    "r1": [("lo", "10.255.0.1/32", "loopback, router ID"), ("eth1", "192.168.0.1/24", "management, to sw1"),
           ("eth2", "10.0.0.0/31", "to r2"), ("eth3", "10.0.0.2/31", "to r3"),
           ("lan0", "172.16.1.1/24", "North Works plant LAN")],
    "r2": [("lo", "10.255.0.2/32", "loopback, router ID"), ("eth1", "192.168.0.2/24", "management, to sw1"),
           ("eth2", "10.0.0.1/31", "to r1"), ("eth3", "10.0.0.4/31", "to r3"),
           ("eth4", None, "spare"), ("lan0", "172.16.2.1/24", "North Works SCADA LAN")],
    "r3": [("lo", "10.255.0.3/32", "loopback, router ID"), ("eth1", "192.168.0.3/24", "management, to sw1"),
           ("eth2", "10.0.0.3/31", "to r1"), ("eth3", "10.0.0.5/31", "to r2"),
           ("lan0", "172.16.3.1/24", "South Reservoir telemetry LAN")],
}
for name, (site, role, status) in ROUTERS.items():
    dev = ensure(nb.dcim.devices, {"name": name}, site=site.id, role=role.id, device_type=dtype.id,
                 platform=platform.id, status=status, local_context_data=LOCAL[name])
    for ifname, address, desc in IFACES[name]:
        kind = "virtual" if ifname in ("lo", "lan0") else "1000base-t"
        iface = nb.dcim.interfaces.get(device_id=dev.id, name=ifname) or \
            nb.dcim.interfaces.create(device=dev.id, name=ifname, type=kind, description=desc,
                                      mgmt_only=ifname == "eth1")
        if address and not nb.ipam.ip_addresses.get(interface_id=iface.id):
            ip = nb.ipam.ip_addresses.create(address=address, status="active",
                                             assigned_object_type="dcim.interface", assigned_object_id=iface.id)
            if ifname == "eth1":
                dev.primary_ip4 = ip.id
                dev.save()
for a, ai, b, bi in [("r1", "eth2", "r2", "eth2"), ("r1", "eth3", "r3", "eth2"), ("r2", "eth3", "r3", "eth3")]:
    ia = nb.dcim.interfaces.get(device=a, name=ai)
    if not ia.cable:
        ib = nb.dcim.interfaces.get(device=b, name=bi)
        nb.dcim.cables.create(a_terminations=[{"object_type": "dcim.interface", "object_id": ia.id}],
                              b_terminations=[{"object_type": "dcim.interface", "object_id": ib.id}],
                              status="connected", label=f"{a}-{b}")
open("/run/ntest-seeded", "w").write("ok\n")
PY
cat > /etc/systemd/system/ntest-seed.service <<'UNIT'
[Unit]
Description=Record Kestrel Water's network in NetBox (labs/auto-network-testing)
ConditionPathExists=!/run/ntest-seeded

[Service]
Type=oneshot
ExecStart=/opt/pyite/venv/bin/python3 /usr/local/lib/ntest/seed.py
# the intents as they were generated after the last change (gen_intents.py, from the ntest-check series)
# /run/ntest-ready only once they are written: a second gen_intents.py run at the same time would leave
# tests/intents.yaml half one file and half the other
ExecStartPost=/bin/sh -c '. /root/ntest/netbox.env && cd /root/ntest && python3 gen_intents.py && touch /run/ntest-ready'
TimeoutStartSec=600
UNIT
systemctl daemon-reload
systemctl start --no-block ntest-seed.service

# ntest-wait: wait until NetBox answers and holds the design, and the intents are generated from it
# (about 30 seconds after the lab starts)
cat > /usr/local/bin/ntest-wait <<'SH'
#!/bin/sh
for i in $(seq 1 120); do
  [ -f /run/ntest-ready ] && exit 0
  sleep 2
done
echo "NetBox does not hold the design yet: systemctl status ntest-seed" >&2; exit 1
SH
chmod +x /usr/local/bin/ntest-wait

# --- Nornir's inventory: production, each router with the NetBox device it is
cat > /root/ntest/nornir/config.yaml <<'YAML'
# Nornir's settings: where the inventory is, and how many routers to work on at once
inventory:
  plugin: SimpleInventory
  options:
    host_file: /root/ntest/nornir/hosts.yaml
    group_file: /root/ntest/nornir/groups.yaml
    defaults_file: /root/ntest/nornir/defaults.yaml
runner:
  plugin: threaded
  options:
    num_workers: 10
logging:
  enabled: false        # pytest sets up Python's logging itself; failures come back in each host's result
YAML
cat > /root/ntest/nornir/groups.yaml <<'YAML'
# the network ctl manages (the twin's routers are on loan to another project this week)
prod:
  platform: linux
  username: netops
twin:
  platform: linux
  username: netops
YAML
cat > /root/ntest/nornir/defaults.yaml <<'YAML'
# every router: SSH with ctl's key (no password exists), and a short timeout
connection_options:
  netmiko:
    extras:
      use_keys: true
      key_file: /root/.ssh/id_ed25519
      conn_timeout: 5
YAML
cat > /root/ntest/nornir/hosts.yaml <<'YAML'
# every router ctl manages: its management address, its network, and the NetBox device it is (or copies)
r1: {hostname: 192.168.0.1, groups: [prod], data: {device: r1}}
r2: {hostname: 192.168.0.2, groups: [prod], data: {device: r2}}
r3: {hostname: 192.168.0.3, groups: [prod], data: {device: r3}}
YAML

# --- the deploy tools (from the source-of-truth module): render from NetBox, load with frr-reload.py
cat > /root/ntest/deploy/frr.j2 <<'J2'
frr version 10.4
frr defaults traditional
hostname {{ hostname }}
service integrated-vtysh-config
!
{% for i in interfaces if i.addresses or not i.enabled %}
interface {{ i.name }}
{% if i.description %}
 description {{ i.description }}
{% endif %}
{% for a in i.addresses %}
 ip address {{ a }}
{% endfor %}
{% if i.name == "lo" %}
 ip ospf area {{ area }}
 ip ospf passive
{% elif i.cabled %}
{% if i.auth %}
 ip ospf authentication message-digest
 ip ospf message-digest-key 1 md5 {{ ospf_key }}
{% endif %}
 ip ospf area {{ area }}
{% if i.cost %}
 ip ospf cost {{ i.cost }}
{% endif %}
{% if i.hello %}
 ip ospf hello-interval {{ i.hello }}
{% endif %}
 ip ospf network point-to-point
{% endif %}
{% if not i.enabled %}
 shutdown
{% endif %}
exit
!
{% endfor %}
router bgp {{ asn }}
 bgp router-id {{ router_id }}
{% for p in peers %}
 neighbor {{ p.address }} remote-as {{ asn }}
 neighbor {{ p.address }} description {{ p.name }}
 neighbor {{ p.address }} update-source lo
{% endfor %}
 !
 address-family ipv4 unicast
{% for n in networks %}
  network {{ n }}
{% endfor %}
{% for p in peers if export %}
  neighbor {{ p.address }} prefix-list EXPORT out
{% endfor %}
 exit-address-family
exit
!
{% for n in export %}
ip prefix-list EXPORT seq {{ loop.index * 5 }} permit {{ n }}
{% endfor %}
{% if export %}
!
{% endif %}
router ospf
 ospf router-id {{ router_id }}
exit
!
J2
cat > /root/ntest/deploy/render.py <<'PY'
#!/usr/bin/env python3
"""render.py: one router's FRR configuration, from NetBox. Production and the twin get it from the same code.

  python3 render.py r1                 r1's configuration
  python3 render.py r1 --hostname t1   the same configuration with t1's hostname, for r1's twin
"""
import argparse
import ipaddress
import os
from pathlib import Path

import jinja2
import pynetbox
import yaml

HERE = Path(__file__).resolve().parent
ROLES = ["core-router", "edge-router"]


def netbox():
    return pynetbox.api(os.environ.get("NETBOX_URL", "http://netbox"), token=os.environ["NETBOX_TOKEN"])


def routers(nb):
    """Every router NetBox lists (devices with a router role), by name, whatever their status: a router taken
    offline for maintenance keeps its iBGP sessions configured on the others, so it rejoins when it comes back."""
    return {d.name: d for d in nb.dcim.devices.filter(role=ROLES)}


def loopback(nb, name):
    """A router's loopback address (its /32 on lo): the OSPF and BGP router ID, and where iBGP sessions end."""
    for ip in nb.ipam.ip_addresses.filter(device=name, interface="lo"):
        if ip.address.endswith("/32"):
            return ip.address.split("/")[0]


def data(nb, device, hostname=None):
    """Everything the template needs for one router, read from NetBox."""
    ctx = device.config_context or {}
    ospf = ctx.get("ospf", {})
    interfaces = []
    for i in sorted(nb.dcim.interfaces.filter(device_id=device.id), key=lambda i: i.name):
        if i.mgmt_only:
            continue
        interfaces.append({
            "name": i.name, "description": i.description, "enabled": i.enabled, "cabled": bool(i.cable),
            "addresses": sorted(ip.address for ip in nb.ipam.ip_addresses.filter(interface_id=i.id)),
            "cost": ospf.get("cost", {}).get(i.name), "hello": ospf.get("hello", {}).get(i.name),
            "auth": ospf.get("auth", {}).get(i.name)})
    lan = [i for i in interfaces if i["name"] == "lan0"]
    return {
        "hostname": hostname or device.name, "router_id": loopback(nb, device.name),
        "area": ospf.get("area", "0.0.0.0"), "asn": ctx["bgp"]["asn"], "interfaces": interfaces,
        "peers": [{"name": n, "address": loopback(nb, n)} for n in sorted(routers(nb)) if n != device.name],
        "networks": [str(ipaddress.ip_interface(a).network) for i in lan for a in i["addresses"]],
        "export": ctx["bgp"].get("export", []),   # CHG-0480: the only prefixes this router may announce in iBGP
        "ospf_key": yaml.safe_load((HERE / "secrets.yaml").read_text())["ospf_md5_key"],
    }


def render(nb, device, hostname=None):
    env = jinja2.Environment(loader=jinja2.FileSystemLoader(HERE), trim_blocks=True, lstrip_blocks=True, keep_trailing_newline=True,
                             undefined=jinja2.StrictUndefined)
    return env.get_template("frr.j2").render(data(nb, device, hostname))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("device")
    ap.add_argument("--hostname")
    a = ap.parse_args()
    nb = netbox()
    print(render(nb, nb.dcim.devices.get(name=a.device), a.hostname), end="")
PY
cat > /root/ntest/deploy/deploy.py <<'PY'
#!/usr/bin/env python3
"""deploy.py: render every active router from NetBox and load it, on production or on the twin.

  python3 deploy.py                  production: r1-r3
  python3 deploy.py --target twin    the twin: t1-t3, each with its production router's configuration

Each router's file goes to /etc/frr/intended/frr.conf, and frr-reload.py changes only the lines that differ from
what FRR runs. A router whose file has not changed is left alone.
"""
import argparse
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import yaml

from render import netbox, render, routers

HOSTS = "/root/ntest/nornir/hosts.yaml"


def targets(target):
    """(host, management address, NetBox device) for each router of one network, from Nornir's inventory."""
    hosts = yaml.safe_load(open(HOSTS))
    return [(h, v["hostname"], v["data"]["device"]) for h, v in hosts.items() if target in v["groups"]]


def push(host, address, text):
    old = subprocess.run(["ssh", address, "cat /etc/frr/intended/frr.conf 2>/dev/null"],
                         stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
    if old == text:
        return f"{host}: unchanged"
    r = subprocess.run(["ssh", address, "cat > /etc/frr/intended/frr.conf && "
                        "/usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf >/dev/null"],
                       input=text, capture_output=True, text=True)
    return f"{host}: loaded" if r.returncode == 0 else f"{host}: FAILED {r.stderr.strip()[-300:]}"


def deploy(target="prod"):
    nb = netbox()
    live = {name: d for name, d in routers(nb).items() if d.status.value == "active"}
    jobs = []
    for host, address, device in targets(target):
        if device not in live:   # planned, offline for maintenance, ...: not ours to configure now
            print(f"{host}: skipped, {device} is not an active router in NetBox")
            continue
        hostname = host if host != device else None
        jobs.append((host, address, render(nb, live[device], hostname)))
    with ThreadPoolExecutor(8) as pool:
        results = list(pool.map(lambda j: push(*j), jobs))
    print("\n".join(results))
    return 0 if not any("FAILED" in r for r in results) else 1


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--target", choices=["prod", "twin"], default="prod")
    sys.exit(deploy(ap.parse_args().target))
PY

# --- change records and the tool that carries them out
cat > /root/ntest/change.py <<'PY'
#!/usr/bin/env python3
"""change.py: carry out one change record from changes/: make its edits in NetBox, then deploy.

  python3 change.py CHG-0470                  edit NetBox, then deploy to production
  python3 change.py CHG-0470 --target twin    edit NetBox, then deploy to the twin only
  python3 change.py CHG-0470 --target none    edit NetBox only
  python3 change.py CHG-0470 --revert         undo the edits in NetBox, then deploy

An edit names a device and one of: an address to add to an interface (add_address), an interface to turn on or
off (enabled), a value in the device's own context data (context: a dotted path, value: what to put there), or
the device's status in NetBox (status: active, offline, planned, ...; --revert sets it back to active).
Every edit looks before it changes, so running a change twice changes nothing the second time.
"""
import argparse
import sys
from pathlib import Path

import yaml

sys.path.insert(0, "/root/ntest/deploy")
from deploy import deploy  # noqa: E402
from render import netbox  # noqa: E402


def set_path(data, path, value):
    keys = path.split(".")
    for k in keys[:-1]:
        data = data.setdefault(k, {})
    data[keys[-1]] = value


def drop_path(data, path):
    keys = path.split(".")
    parents = [data]
    for k in keys[:-1]:
        parents.append(parents[-1].get(k, {}))
    parents[-1].pop(keys[-1], None)
    for k, parent in zip(reversed(keys[:-1]), reversed(parents[:-1])):   # remove what the edit left empty
        if parent.get(k) == {}:
            parent.pop(k)


def apply(nb, edit, revert):
    dev = nb.dcim.devices.get(name=edit["device"])
    if "context" in edit:
        local = dev.local_context_data or {}
        drop_path(local, edit["context"]) if revert else set_path(local, edit["context"], edit["value"])
        dev.local_context_data = local or None
        dev.save()
        return f"{dev.name} context {edit['context']}: " + ("removed" if revert else f"{edit['value']}")
    if "status" in edit:
        dev.status = "active" if revert else edit["status"]
        dev.save()
        return f"{dev.name} status: {dev.status}"
    iface = nb.dcim.interfaces.get(device_id=dev.id, name=edit["interface"])
    if "add_address" in edit:
        ip = nb.ipam.ip_addresses.get(address=edit["add_address"], interface_id=iface.id)
        if revert and ip:
            ip.delete()
        elif not revert and not ip:
            nb.ipam.ip_addresses.create(address=edit["add_address"], status="active",
                                        assigned_object_type="dcim.interface", assigned_object_id=iface.id)
        return f"{dev.name} {iface.name} {edit['add_address']}: " + ("removed" if revert else "added")
    if "enabled" in edit:
        iface.enabled = (not edit["enabled"]) if revert else edit["enabled"]
        iface.save()
        return f"{dev.name} {iface.name}: " + ("enabled" if iface.enabled else "disabled")
    raise SystemExit(f"unknown edit: {edit}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("change", help="a change id, e.g. CHG-0470 (the file changes/CHG-0470.yaml)")
    ap.add_argument("--target", choices=["prod", "twin", "none"], default="prod")
    ap.add_argument("--revert", action="store_true")
    a = ap.parse_args()
    record = yaml.safe_load((Path("/root/ntest/changes") / f"{a.change}.yaml").read_text())
    nb = netbox()
    print(f"{record['id']}: {record['title']}" + (" (revert)" if a.revert else ""))
    for edit in record["netbox"]:
        print("  NetBox:", apply(nb, edit, a.revert))
    if a.target == "none":
        return 0
    return deploy(a.target)


if __name__ == "__main__":
    sys.exit(main())
PY
cat > /root/ntest/changes/CHG-0470.yaml <<'YAML'
id: CHG-0470
title: "r2: route North Works' new SCADA LAN, 172.16.2.0/24"
requested_by: plant operations
netbox:          # what the change does to the source of truth; change.py makes these edits, then deploys
  - {device: r2, interface: lan0, add_address: 172.16.2.1/24}
expect:          # what its author says will change on the routers, as "router section key"
  - r1 routes 172.16.2.0/24
  - r2 routes 172.16.2.0/24
  - r3 routes 172.16.2.0/24
tested: pre/post (6 passed), intent suite on the twin and on production (21 passed)
YAML
cat > /root/ntest/changes/CHG-0476.yaml <<'YAML'
id: CHG-0476
title: "r1-r3: authenticate OSPF on the radio link (both ends)"
requested_by: security review (routing protocol authentication)
netbox:          # the key itself is in deploy/secrets.yaml, never in NetBox or in a change record
  - {device: r3, context: ospf.auth.eth2, value: md5}
  - {device: r1, context: ospf.auth.eth3, value: md5}
expect: []
tested: pre/post (6 passed), intent suite on the twin and on production (21 passed)
YAML
cat > /root/ntest/changes/CHG-0479.yaml <<'YAML'
id: CHG-0479
title: "r1: replace the power supply (maintenance window Tue 02:00-04:00)"
requested_by: North Works facilities
netbox:          # while the router is down for the work, NetBox marks it offline: deploys and the intents skip it
  - {device: r1, status: offline}
expect: []
after: "router back up 03:10, OSPF and BGP sessions up, work order closed"
tested: none (no configuration change)
YAML
cat > /root/ntest/changes/CHG-0480.yaml <<'YAML'
id: CHG-0480
title: "every router: announce only its own site LAN in iBGP (export lists)"
requested_by: security review (route filtering)
netbox:          # each router's export list, in its own context data; the template turns it into a prefix list
  - {device: r1, context: bgp.export, value: [172.16.1.0/24]}
  - {device: r2, context: bgp.export, value: [172.16.2.0/24]}
  - {device: r3, context: bgp.export, value: [172.16.30.0/24]}
expect: []       # the lists permit what each router announces already, so nothing should move
tested: intent suite on production (7 passed); twin not available this week
YAML
cat > /root/ntest/changes/LOG.txt <<'TXT'
Kestrel Water network changes, newest first. Each record is changes/<id>.yaml; python3 change.py <id> carries it out.

CHG-0480  every router: announce only its own site LAN in iBGP          approved  done Wed 16 Dec  intent suite green
CHG-0479  r1: replace the power supply (maintenance window)             approved  done Tue 15 Dec  work order closed
CHG-0476  r1-r3: authenticate OSPF on the radio link (both ends)        approved  done 14 Dec      twin + prod green
CHG-0471  r3: route the reservoir's new camera LAN, 172.16.4.0/24       returned  failed pre/post (OSPF cost)
CHG-0470  r2: route North Works' new SCADA LAN, 172.16.2.0/24           approved  done 11 Dec      twin + prod green
CHG-0466  r1-r3: iBGP between loopbacks, OSPF area 0 underneath         approved  done 9 Dec
TXT


# --- the team's tools and suites, as the ntest-check series left them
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
cat > /root/ntest/diff.py <<'PY'
"""diff.py: what changed between two snapshots, one line per changed piece of state.

  python3 diff.py before after
"""
import json
import sys
from pathlib import Path


def load(name):
    return json.loads((Path("/root/ntest/snapshots") / f"{name}.json").read_text())


def differences(before, after):
    """Every (router, section, key) whose value differs, with the value before and after (None: not there)."""
    out = []
    for router in sorted(set(before) | set(after)):
        for section in sorted(set(before.get(router, {})) | set(after.get(router, {}))):
            old, new = before.get(router, {}).get(section, {}), after.get(router, {}).get(section, {})
            for key in sorted(set(old) | set(new)):
                if old.get(key) != new.get(key):
                    out.append((router, section, key, old.get(key), new.get(key)))
    return out


if __name__ == "__main__":
    for router, section, key, old, new in differences(load(sys.argv[1]), load(sys.argv[2])):
        print(f"{router} {section} {key}: {old or '-'} -> {new or '-'}")
PY
cat > /root/ntest/gen_intents.py <<'PY'
"""gen_intents.py: turn NetBox's design into the intents the network must meet, written to tests/intents.yaml.

Each intent is one sentence the network must make true, with the data to check it:
  links       every cable between two routers: both interfaces up
  ospf        on each end of every cable: the router on the other end is an OSPF neighbor, Full
  bgp         every router: an Established iBGP session to every other router's loopback
  loopbacks   every router: every other router's loopback answers a ping
"""
import os
from itertools import permutations
from pathlib import Path

import pynetbox
import yaml

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
routers = {d.name: d for d in nb.dcim.devices.filter(role=["core-router", "edge-router"], status="active")}
loopback = {ip.assigned_object.device.name: ip.address.split("/")[0]
            for ip in nb.ipam.ip_addresses.filter(device=list(routers), interface="lo")
            if ip.address.endswith("/32")}

links = []
for cable in nb.dcim.cables.filter(device=list(routers), status="connected"):
    a, b = cable.a_terminations[0], cable.b_terminations[0]
    if a.device.name in routers and b.device.name in routers:
        links.append({"a": a.device.name, "a_if": a.name, "b": b.device.name, "b_if": b.name})
links.sort(key=lambda l: (l["a"], l["a_if"]))

ospf = []
for l in links:
    ospf.append({"router": l["a"], "interface": l["a_if"], "neighbor": l["b"], "neighbor_id": loopback[l["b"]]})
    ospf.append({"router": l["b"], "interface": l["b_if"], "neighbor": l["a"], "neighbor_id": loopback[l["a"]]})

pairs = list(permutations(sorted(loopback), 2))          # every (router, other router), both ways round
bgp = [{"router": r, "peer": p, "address": loopback[p]}
       for r, p in pairs if "bgp" in routers[r].config_context and "bgp" in routers[p].config_context]
loopbacks = [{"router": r, "target": t, "address": loopback[t], "source": loopback[r]} for r, t in pairs]

intents = {"links": links, "ospf": ospf, "bgp": bgp, "loopbacks": loopbacks}
out = Path("/root/ntest/tests/intents.yaml")
out.write_text("# written by gen_intents.py from NetBox: run it again, don't edit this\n" +
               yaml.safe_dump(intents, sort_keys=False))
print(f"{out}: " + ", ".join(f"{len(v)} {k}" for k, v in intents.items()))
PY
cat > /root/ntest/tests/test_change.py <<'PY'
"""test_change.py: a change may change what its record promises (expect:), and nothing else.

  pytest tests/test_change.py --change CHG-0470 --before before --after after
"""
from pathlib import Path

import pytest
import yaml

from diff import differences, load

ROUTERS = ["r1", "r2", "r3"]


@pytest.fixture(scope="module")
def changed(request):
    """The keys ("r1 routes 172.16.2.0/24") that differ between the two snapshots."""
    before, after = load(request.config.getoption("--before")), load(request.config.getoption("--after"))
    return {f"{r} {s} {k}": (old, new) for r, s, k, old, new in differences(before, after)}


@pytest.fixture(scope="module")
def promised(request):
    """The keys the change record says will change."""
    name = request.config.getoption("--change")
    record = yaml.safe_load((Path("/root/ntest/changes") / f"{name}.yaml").read_text())
    return set(record["expect"])


@pytest.mark.parametrize("router", ROUTERS)
def test_nothing_unexpected(router, changed, promised):
    surprises = {k: v for k, v in changed.items() if k.startswith(router + " ") and k not in promised}
    assert not surprises, f"{router} changed where the record promised nothing: {surprises}"


@pytest.mark.parametrize("router", ROUTERS)
def test_promise_kept(router, changed, promised):
    missing = {k for k in promised if k.startswith(router + " ") and k not in changed}
    assert not missing, f"{router} did not change as the record promised: {sorted(missing)}"
PY
cat > /root/ntest/tests/test_intent.py <<'PY'
"""test_intent.py: one test per intent in intents.yaml. A test's name says which intent it checks.

  pytest tests/test_intent.py                  production
  pytest tests/test_intent.py --target twin    the twin
"""
from pathlib import Path

import pytest
import yaml
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

from state import collect

INTENTS = yaml.safe_load((Path(__file__).parent / "intents.yaml").read_text())


@pytest.fixture(scope="session")
def target(request):
    return request.config.getoption("--target")


@pytest.fixture(scope="session")
def state(target):
    """Every router's state, read once for the whole run."""
    return collect(target)


@pytest.fixture(scope="session")
def pings(target):
    """Ping every loopback intent from its router, all routers at once: {(router, address): answered}."""
    def ping_all(task):
        mine = [i for i in INTENTS["loopbacks"] if i["router"] == task.host["device"]]
        out = {}
        for i in mine:
            reply = task.run(task=netmiko_send_command,
                             command_string=f"ping -c 2 -W 1 -I {i['source']} {i['address']}")
            out[(i["router"], i["address"])] = " 0% packet loss" in reply.result
        return out
    nr = InitNornir(config_file="/root/ntest/nornir/config.yaml")
    results = nr.filter(filter_func=lambda h: h.has_parent_group(target)).run(task=ping_all)
    answered = {}
    for multi in results.values():
        answered.update(multi.result or {})
    return answered


@pytest.mark.parametrize("link", INTENTS["links"], ids=lambda l: f"{l['a']}:{l['a_if']}-{l['b']}:{l['b_if']}")
def test_link_up(state, link):
    for router, iface in ((link["a"], link["a_if"]), (link["b"], link["b_if"])):
        assert state[router]["interfaces"].get(iface) == "up", f"{router} {iface} is not up"


@pytest.mark.parametrize("n", INTENTS["ospf"], ids=lambda n: f"{n['router']}:{n['interface']}-{n['neighbor']}")
def test_ospf_neighbor(state, n):
    seen = state[n["router"]]["ospf"].get(n["neighbor_id"], "none")
    assert seen == f"Full {n['interface']}", f"{n['router']} sees {n['neighbor']} ({n['neighbor_id']}) as: {seen}"


@pytest.mark.parametrize("s", INTENTS["bgp"], ids=lambda s: f"{s['router']}-{s['peer']}")
def test_bgp_session(state, s):
    seen = state[s["router"]]["bgp"].get(s["address"], "no session")
    assert seen == "Established", f"{s['router']} to {s['peer']} ({s['address']}): {seen}"


@pytest.mark.parametrize("lb", INTENTS["loopbacks"], ids=lambda lb: f"{lb['router']}->{lb['target']}")
def test_loopback_reachable(pings, lb):
    assert pings.get((lb["router"], lb["address"])), f"{lb['router']} gets no answer from {lb['target']} ({lb['address']})"
PY

# the pipeline's reports from the last runs (JUnit XML, as pytest --junitxml wrote them)
cat > /root/ntest/reports/CHG-0476.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?><testsuites name="pytest tests"><testsuite name="pytest" errors="0" failures="0" skipped="0" tests="21" time="3.6" timestamp="2026-12-14T10:42:07" hostname="ctl"><testcase classname="tests.test_intent" name="test_link_up[r1:eth2-r2:eth2]" time="0.010" /><testcase classname="tests.test_intent" name="test_link_up[r1:eth3-r3:eth2]" time="0.010" /><testcase classname="tests.test_intent" name="test_link_up[r2:eth3-r3:eth3]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r1:eth2-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r2:eth2-r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r1:eth3-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r3:eth2-r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r2:eth3-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r3:eth3-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r1-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r1-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r2-r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r2-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r3-r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r3-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r1->r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r1->r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r2->r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r2->r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r3->r1]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r3->r2]" time="0.010" /></testsuite></testsuites>
XML
cat > /root/ntest/reports/CHG-0480.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?><testsuites name="pytest tests"><testsuite name="pytest" errors="0" failures="0" skipped="0" tests="7" time="3.6" timestamp="2026-12-16T09:15:31" hostname="ctl"><testcase classname="tests.test_intent" name="test_link_up[r2:eth3-r3:eth3]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r2:eth3-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_ospf_neighbor[r3:eth3-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r2-r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_bgp_session[r3-r2]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r2->r3]" time="0.010" /><testcase classname="tests.test_intent" name="test_loopback_reachable[r3->r2]" time="0.010" /></testsuite></testsuites>
XML

# --- pytest's settings and the suite's options
cat > /root/ntest/pytest.ini <<'INI'
[pytest]
# run from /root/ntest: the tests are in tests/, and state.py, diff.py and the rest are importable from here
pythonpath = .
testpaths = tests
addopts = -p no:cacheprovider
INI
cat > /root/ntest/conftest.py <<'PY'
"""conftest.py: the suite's own command-line options. pytest reads this file before it collects any test."""


def pytest_addoption(parser):
    parser.addoption("--target", default="prod", choices=["prod", "twin"],
                     help="the network to test: production (r1-r3); the twin is away this week")
    parser.addoption("--change", help="the change record test_change.py checks, e.g. CHG-0470")
    parser.addoption("--before", default="before", help="the snapshot from before the change (snapshots/NAME.json)")
    parser.addoption("--after", default="after", help="the snapshot from after it")
PY

# --- helpers for the Tests panel
cat > /usr/local/bin/ntest-report <<'SH'
#!/usr/bin/env python3
"""ntest-report A.xml [B.xml]: each test's result in one or two pytest reports (JUnit XML), side by side."""
import sys
import xml.etree.ElementTree as ET


def results(path):
    out = {}
    for case in ET.parse(path).getroot().iter("testcase"):
        kind = next((c.tag for c in case if c.tag in ("failure", "error", "skipped")), "passed")
        out[case.get("name")] = {"failure": "FAILED", "error": "ERROR"}.get(kind, kind)
    return out


files = sys.argv[1:3]
if not files:
    sys.exit("usage: ntest-report A.xml [B.xml]")
runs = [results(f) for f in files]
names = sorted(set().union(*runs))
width = max([len(n) for n in names] + [10])
print(f"{'test':<{width}}  " + "  ".join(f"{f.rsplit('/', 1)[-1]:<14}" for f in files))
for n in names:
    print(f"{n:<{width}}  " + "  ".join(f"{r.get(n, '-'):<14}" for r in runs))
for f, r in zip(files, runs):
    v = list(r.values())
    print(f"{f}: {v.count('passed')} passed, {v.count('FAILED') + v.count('ERROR')} failed, {len(v)} in all")
SH
chmod +x /usr/local/bin/ntest-report
# ntest-settle [prod|twin] [--up]: wait until the routers stop changing, so a snapshot or a test run sees the network
# after a change, not during it: the same routes, OSPF neighbor states and BGP session states in 3 reads in a row,
# 2 seconds apart (at most 2 minutes). With --up, also wait until every BGP session is Established and every OSPF
# interface that is up (and not passive) has a Full neighbor. It can't see a change that hasn't started yet: a
# neighbor that is still inside its dead interval.
cat > /usr/local/bin/ntest-settle <<'SH'
#!/bin/sh
case "$1" in twin) ips="11 12 13" ;; *) ips="1 2 3" ;; esac
up=0; [ "$2" = --up ] || [ "$1" = --up ] && up=1
last=""; same=0
for i in $(seq 1 60); do
  now=$(for n in $ips; do
    ssh -n 192.168.0.$n "vtysh -c 'show ip route json' -c 'show ip ospf neighbor json' -c 'show bgp ipv4 unicast summary json' -c 'show ip ospf interface json'" 2>/dev/null \
      | jq -cs '[.[0] | to_entries[] | {(.key): [.value[] | select(.selected) | [.nexthops[] | .ip, .interfaceName]]}],
                [.[1].neighbors | to_entries[] | {(.key): [.value[].nbrState]}], [(.[2].peers // {}) | to_entries[] | {(.key): .value.state}],
                {alone: [.[3].interfaces | to_entries[] | select(.value.ifUp and .value.ospfEnabled and (.value.timerPassiveIface | not)
                         and ((.value.nbrAdjacentCount // 0) < 1)) | .key]}' || echo unreadable
  done)
  if [ "$up" = 1 ] && echo "$now" | grep -qE 'unreadable|"alone":\["|"(Init|2-Way|ExStart|Exchange|Loading|Idle|Connect|Active|OpenSent|OpenConfirm)'; then
    same=0
  elif [ -n "$now" ] && [ "$now" = "$last" ]; then
    same=$((same + 1)); [ $same -ge 2 ] && exit 0
  else
    same=0
  fi
  last=$now; sleep 2
done
echo "the routers did not settle within 2 minutes" >&2; exit 1
SH
chmod +x /usr/local/bin/ntest-settle
