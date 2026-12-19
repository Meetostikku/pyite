#!/bin/bash
# ctl: the controller. Python with pynetbox, Ansible with the netbox.netbox collection and OpenSSH are in the
# image (pyite/auto); this script gives ctl its address, the SSH key the routers trust, the NetBox login, and the
# files the labs start from, under /root/sot.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

# --- SSH to the routers: a test key pair for this lab series only (netops on r1–r3 trusts its public half)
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

# --- NetBox: where it is and the API token, kept out of every script. A test token for this lab series only:
# the superuser admin's, made when pyite/netbox-db's database was built. The web login is admin / netbox-lab-pw.
mkdir -p /root/sot
cat > /root/sot/netbox.env <<'ENV'
# NetBox's address and an API token, read by pynetbox scripts, Ansible's netbox.netbox modules and its inventory.
export NETBOX_URL=http://netbox
export NETBOX_API=http://netbox
export NETBOX_TOKEN=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
# the same two, under the names OpenTofu's netbox provider reads (sot-nb-ipam)
export NETBOX_SERVER_URL=$NETBOX_URL
export NETBOX_API_TOKEN=$NETBOX_TOKEN
ENV
chmod 600 /root/sot/netbox.env
grep -q sot/netbox.env /root/.bashrc 2>/dev/null || echo '. /root/sot/netbox.env' >> /root/.bashrc
mkdir -p /root/sot/model /root/sot/design /root/sot/ansible/templates /root/sot/ipam/tofu /root/sot/reconcile

# --- the design, written as code (sot-nb-load): gen_design.py checks it and writes network.yml
cat > /root/sot/design/gen_design.py <<'PY'
#!/usr/bin/env python3
"""Kestrel Water's lab network, as data for NetBox. Run: python3 gen_design.py  ->  network.yml

Everything the loader puts into NetBox comes from here, so the design stays consistent: every cable joins two
interfaces that exist, every address sits inside a prefix of the plan, and no address is used twice. The script
stops with an error when one of those breaks, before anything reaches NetBox.
"""
import ipaddress
import sys
from pathlib import Path

import yaml

OUT = Path(__file__).resolve().parent / "network.yml"

sites = [
    {"name": "North Works", "slug": "north-works", "status": "active", "description": "Treatment works: r1 and r2"},
    {"name": "South Reservoir", "slug": "south-reservoir", "status": "active", "description": "Reservoir: r3, the uplink"},
]
manufacturers = [{"name": "FRRouting", "slug": "frrouting"}]
device_types = [{"model": "FRR router", "slug": "frr-router", "manufacturer": "FRRouting", "u_height": 1}]
device_roles = [
    {"name": "Core router", "slug": "core-router", "color": "3f51b5"},
    {"name": "Edge router", "slug": "edge-router", "color": "ff9800"},
]
platforms = [{"name": "FRR", "slug": "frr", "manufacturer": "FRRouting"}]

ROUTERS = {  # name: (site, role, loopback)
    "r1": ("North Works", "Core router", "10.255.0.1/32"),
    "r2": ("North Works", "Core router", "10.255.0.2/32"),
    "r3": ("South Reservoir", "Edge router", "10.255.0.3/32"),
}
LINKS = [  # (a, a interface, b, b interface, the link's /31)
    ("r1", "eth2", "r2", "eth2", "10.0.0.0/31"),
    ("r1", "eth3", "r3", "eth2", "10.0.0.2/31"),
]
CABLES_ONLY = [  # (a, a interface, b, b interface): cabled, but no addresses planned yet
]
EXTRA_PREFIXES = [  # prefixes outside the router links and loopbacks: {"prefix": ..., "status": ..., "description": ...}
]
EXTRA_ADDRESSES = [  # (device, interface, address, description): addresses outside the router design
]
prefixes = [
    {"prefix": "192.168.0.0/24", "status": "active", "description": "lab LAN: management of r1-r3, ctl and NetBox"},
    {"prefix": "10.0.0.0/24", "status": "container", "description": "router links, one /31 each"},
    {"prefix": "10.255.0.0/24", "status": "container", "description": "router loopbacks, one /32 each"},
] + [{"prefix": p, "status": "active", "description": f"{a}-{b} link"} for a, _, b, _, p in LINKS] + EXTRA_PREFIXES

devices, interfaces, cables, ip_addresses, primary_ips = [], [], [], [], []
for n, (name, (site, role, lo)) in enumerate(ROUTERS.items(), start=1):
    devices.append({"name": name, "site": site, "device_role": role, "device_type": "FRR router", "platform": "FRR",
                    "status": "active"})
    interfaces.append({"device": name, "name": "lo", "type": "virtual", "description": "loopback, OSPF router ID"})
    interfaces.append({"device": name, "name": "eth1", "type": "1000base-t", "mgmt_only": True,
                       "description": "management, to sw1"})
    for i in ("eth2", "eth3"):
        interfaces.append({"device": name, "name": i, "type": "1000base-t"})
    mgmt = f"192.168.0.{n}/24"
    ip_addresses += [
        {"address": mgmt, "status": "active", "assigned_object": {"device": name, "name": "eth1"}},
        {"address": lo, "status": "active", "assigned_object": {"device": name, "name": "lo"}},
    ]
    primary_ips.append({"name": name, "primary_ip4": mgmt})
for a, ai, b, bi, p in LINKS:
    net = ipaddress.ip_network(p)
    cables.append({"termination_a_type": "dcim.interface", "termination_a": {"device": a, "name": ai},
                   "termination_b_type": "dcim.interface", "termination_b": {"device": b, "name": bi},
                   "type": "cat6", "status": "connected", "label": f"{a}-{b}"})
    for (dev, ifn, other), host in zip(((a, ai, b), (b, bi, a)), net):   # a /31: both addresses usable (RFC 3021)
        ip_addresses.append({"address": f"{host}/{net.prefixlen}", "status": "active",
                             "assigned_object": {"device": dev, "name": ifn}})
        for i in interfaces:
            if i["device"] == dev and i["name"] == ifn:
                i["description"] = f"to {other}"

for dev, ifn, address, desc in EXTRA_ADDRESSES:
    ip_addresses.append({"address": address, "status": "active", "description": desc,
                         "assigned_object": {"device": dev, "name": ifn}})
for a, ai, b, bi in CABLES_ONLY:
    cables.append({"termination_a_type": "dcim.interface", "termination_a": {"device": a, "name": ai},
                   "termination_b_type": "dcim.interface", "termination_b": {"device": b, "name": bi},
                   "type": "cat6", "status": "connected", "label": f"{a}-{b}"})

# ---- consistency checks: the design must hold together before NetBox sees it
errors = []
ifaces = {(i["device"], i["name"]) for i in interfaces}
for c in cables:
    for end in (c["termination_a"], c["termination_b"]):
        if (end["device"], end["name"]) not in ifaces:
            errors.append(f"cable {c['label']}: {end['device']} {end['name']} is not an interface of the design")
plan = [ipaddress.ip_network(p["prefix"]) for p in prefixes]
seen = {}
for ip in ip_addresses:
    host = ipaddress.ip_interface(ip["address"])
    if not any(host.ip in p for p in plan):
        errors.append(f"{ip['address']} is in no prefix of the plan")
    if host.ip in seen:
        errors.append(f"{ip['address']} is used twice: {seen[host.ip]} and {ip['assigned_object']}")
    seen[host.ip] = ip["assigned_object"]
    if (ip["assigned_object"]["device"], ip["assigned_object"]["name"]) not in ifaces:
        errors.append(f"{ip['address']} is on {ip['assigned_object']}, which is not an interface of the design")
if errors:
    sys.exit("design errors:\n  " + "\n  ".join(errors))

data = {k: v for k, v in locals().items() if k in (
    "sites", "manufacturers", "device_types", "device_roles", "platforms", "devices", "interfaces", "cables",
    "prefixes", "ip_addresses", "primary_ips")}
OUT.write_text("# written by gen_design.py: edit that, not this\n" + yaml.safe_dump(data, sort_keys=False))
print(f"{OUT}: {len(devices)} devices, {len(interfaces)} interfaces, {len(cables)} cables, "
      f"{len(prefixes)} prefixes, {len(ip_addresses)} IP addresses")
PY
chmod +x /root/sot/design/gen_design.py
(cd /root/sot/design && python3 gen_design.py >/dev/null)

# --- the change records the network team keeps (sot-nb-reconcile reads them)
cat > /root/sot/reconcile/changes.txt <<'TXT'
Kestrel Water network changes, newest first

CHG-0458  r2: FRR configuration backup job added on ctl                    approved  done 14 Dec
CHG-0457  r1: add the DNS resolver service address 10.255.1.53/32          approved  done 12 Dec
          on the loopback, so OSPF carries it to every site.
          NetBox: not recorded yet (owner: network team)
CHG-0452  r3: replace the eth2 patch cable to r1                           approved  done  2 Dec
CHG-0449  r1, r2: management addresses moved to 192.168.0.0/24             approved  done 28 Nov
TXT

# --- the Ansible project (sot-nb-load, sot-nb-inventory)
cat > /root/sot/ansible/ansible.cfg <<'CONF'
[defaults]
# the loader's inventory: only localhost. Playbooks for the routers name theirs: -i netbox.yml (sot-nb-inventory)
inventory = localhost.yml
remote_user = netops
interpreter_python = auto_silent
retry_files_enabled = False
# NetBox's slugs have dashes (core-router), group names may not: make device_roles_core-router device_roles_core_router
force_valid_group_names = always
CONF
cat > /root/sot/ansible/localhost.yml <<'YAML'
# The loader talks to NetBox's API from ctl itself, so it needs only localhost.
all:
  hosts:
    localhost:
      ansible_connection: local
YAML
cat > /root/sot/ansible/load.yml <<'YAML'
# Load Kestrel Water's design (../design/network.yml) into NetBox. Safe to run again: each netbox.netbox module
# looks the object up first and changes only what differs. Run: ansible-playbook load.yml
- name: Load the design into NetBox
  hosts: localhost
  gather_facts: false
  vars_files:
    - ../design/network.yml
  module_defaults:
    group/netbox.netbox.netbox:
      netbox_url: "{{ lookup('env', 'NETBOX_URL') }}"
      netbox_token: "{{ lookup('env', 'NETBOX_TOKEN') }}"
  tasks:
    # ---------------------------------------------------------------- places and catalogue
    - name: Sites
      netbox.netbox.netbox_site: {data: "{{ item }}", state: present}
      loop: "{{ sites }}"
      loop_control: {label: "{{ item.name }}"}
    - name: Manufacturers
      netbox.netbox.netbox_manufacturer: {data: "{{ item }}", state: present}
      loop: "{{ manufacturers }}"
      loop_control: {label: "{{ item.name }}"}
    - name: Device types
      netbox.netbox.netbox_device_type: {data: "{{ item }}", state: present}
      loop: "{{ device_types }}"
      loop_control: {label: "{{ item.model }}"}
    - name: Device roles
      netbox.netbox.netbox_device_role: {data: "{{ item }}", state: present}
      loop: "{{ device_roles }}"
      loop_control: {label: "{{ item.name }}"}
    - name: Platforms
      netbox.netbox.netbox_platform: {data: "{{ item }}", state: present}
      loop: "{{ platforms }}"
      loop_control: {label: "{{ item.name }}"}
    # ---------------------------------------------------------------- devices and cabling
    - name: Devices
      netbox.netbox.netbox_device: {data: "{{ item }}", state: present}
      loop: "{{ devices }}"
      loop_control: {label: "{{ item.name }}"}
    - name: Interfaces
      netbox.netbox.netbox_device_interface: {data: "{{ item }}", state: present}
      loop: "{{ interfaces }}"
      loop_control: {label: "{{ item.device }} {{ item.name }}"}
    - name: Cables
      netbox.netbox.netbox_cable: {data: "{{ item }}", state: present}
      loop: "{{ cables }}"
      loop_control: {label: "{{ item.label }}"}
    # ---- IPAM: prefixes, addresses, primary IPs (sot-nb-load, Task 2)
YAML
cat > /root/sot/ansible/templates/README <<'TXT'
The FRR templates of sot-nb-inventory go here: base.j2, core.j2 and edge.j2.
TXT

# --- two helpers for the Tests panel: NetBox's object counts, and NetBox next to the routers
cat > /usr/local/bin/sot-counts <<'SH'
#!/bin/sh
# sot-counts: how many of each object NetBox holds (one API call each, ?limit=1 so only the count comes back)
. /root/sot/netbox.env
for p in dcim/sites dcim/devices dcim/interfaces dcim/cables ipam/prefixes ipam/ip-addresses; do
  n=$(curl -s -m 5 -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/$p/?limit=1" | jq -r '.count // "?"')
  printf '%-18s %s\n' "$p" "$n"
done
SH
cat > /usr/local/bin/sot-compare <<'SH'
#!/bin/sh
# sot-compare: for each router, the addresses NetBox records and the addresses the router really has, side by side
. /root/sot/netbox.env
for r in r1 r2 r3; do
  echo "== $r"
  echo "   NetBox:  $(curl -s -m 5 -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/ip-addresses/?device=$r&limit=0" \
    | jq -r '[.results[] | "\(.assigned_object.name) \(.address)"] | sort | join(", ")')"
  echo "   router:  $(ssh 192.168.0.${r#r} ip -j addr show 2>/dev/null | jq -r '[.[] | select(.ifname != "eth0") | .ifname as $i
    | .addr_info[] | select(.family == "inet" and .local != "127.0.0.1") | "\($i) \(.local)/\(.prefixlen)"] | sort | join(", ")')"
done
SH
chmod +x /usr/local/bin/sot-counts /usr/local/bin/sot-compare

# sot-wait: wait until NetBox's API answers (it is ready about 15 seconds after the lab starts)
cat > /usr/local/bin/sot-wait <<'SH'
#!/bin/sh
. /root/sot/netbox.env
for i in $(seq 1 90); do
  curl -sf -m 3 -o /dev/null -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/status/" && exit 0
  sleep 2
done
echo "NetBox did not answer at $NETBOX_URL within 3 minutes" >&2; exit 1
SH
chmod +x /usr/local/bin/sot-wait
