#!/bin/bash
# ctl: the controller of Kestrel Water's network, the morning after. The same tools as in the nb series (pyite/auto):
# NetBox's design, Ansible's project in /root/sot/ansible (NetBox as its inventory, site.yml), and the SSH key the
# routers trust. sot-seed.service records the network in NetBox once NetBox is up (/run/sot-seeded when done).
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

# --- NetBox: its address and the token of the nightly job (sot-troubleshooting's tickets start here)
mkdir -p /root/sot/ansible/templates /root/sot/ansible/build
cat > /root/sot/netbox.env <<'ENV'
# NetBox's address and the API token of the nightly configuration job, read by Ansible's inventory and modules.
export NETBOX_URL=http://netbox
export NETBOX_API=http://netbox
export NETBOX_TOKEN=nbt_kwnightly001.ZK3hq0bWfJ8sVtR2yLm5Xc7nPd4aUeGi6oTj9wQr
ENV
chmod 600 /root/sot/netbox.env
grep -q sot/netbox.env /root/.bashrc 2>/dev/null || echo '. /root/sot/netbox.env' >> /root/.bashrc

# --- the Ansible project, as the nightly job runs it: cd /root/sot/ansible && ansible-playbook site.yml
cd /root/sot/ansible
cat > ansible.cfg <<'CONF'
[defaults]
inventory = netbox.yml
remote_user = netops
interpreter_python = auto_silent
retry_files_enabled = False
# NetBox's slugs have dashes (core-router), group names may not: make device_roles_core-router device_roles_core_router
force_valid_group_names = always
CONF
cat > netbox.yml <<'YAML'
# Ansible's inventory, read from NetBox at every run. The token comes from NETBOX_TOKEN (/root/sot/netbox.env).
plugin: netbox.netbox.nb_inventory
api_endpoint: http://netbox
group_by:
  - device_roles
  - sites
query_filters:
  - status: active
  - has_primary_ip: "true"
interfaces: true
YAML
cat > templates/base.j2 <<'J2'
! {{ ansible_managed }}
frr version 10.4
frr defaults traditional
hostname {{ inventory_hostname }}
service integrated-vtysh-config
!
{% for intf in interfaces | rejectattr('mgmt_only') | sort(attribute='name') %}
interface {{ intf.name }}
{% if intf.description %}
 description {{ intf.description }}
{% endif %}
{% for ip in intf.ip_addresses %}
 ip address {{ ip.address }}
{% endfor %}
{% if intf.ip_addresses and intf.name == 'lo' %}
 ip ospf area 0
 ip ospf passive
{% elif intf.ip_addresses %}
 ip ospf area 0
 ip ospf network point-to-point
{% endif %}
exit
!
{% endfor %}
router ospf
 ospf router-id {{ (interfaces | selectattr('name', 'equalto', 'lo') | first).ip_addresses[0].address.split('/')[0] }}
{% block ospf_extra %}{% endblock %}
exit
!
J2
cat > templates/core.j2 <<'J2'
{% extends "base.j2" %}
J2
cat > templates/edge.j2 <<'J2'
{% extends "base.j2" %}
{% block ospf_extra %}
 default-information originate always
{% endblock %}
J2
cat > site.yml <<'YAML'
# Configure r1–r3 from NetBox: the core template for the core routers, the edge template for the edge routers
- name: Configure the core routers
  hosts: device_roles_core_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/core.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed

- name: Configure the edge routers
  hosts: device_roles_edge_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/edge.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed
YAML
cd /

# --- NetBox's web login (a test login for this lab only)
printf 'admin netbox-lab-pw\n' > /root/sot/web-login.txt
chmod 600 /root/sot/web-login.txt

# --- the change log the team keeps
cat > /root/sot/changes.txt <<'TXT'
Kestrel Water network changes, newest first

CHG-0463  NetBox: API tokens rotated (all old tokens deleted)              approved  done Mon 06:10
CHG-0461  r3: edge router for South Reservoir, carries the uplink          approved  done Fri
          (announces the default route into OSPF)
CHG-0460  r2-r3 link 10.0.0.4/31: r2 eth3 .4, r3 eth3 .5                    approved  done Fri
TXT

# --- sot-wait: wait until NetBox answers and the network is recorded in it
cat > /usr/local/bin/sot-wait <<'SH'
#!/bin/sh
for i in $(seq 1 120); do [ -e /run/sot-seeded ] && exit 0; sleep 2; done
echo "NetBox isn't ready yet (sot-seed.service: systemctl status sot-seed)" >&2; exit 1
SH
chmod +x /usr/local/bin/sot-wait

# --- sot-seed: record the network in NetBox, as it stood after the nightly run on Sunday
mkdir -p /usr/local/lib/sot
cat > /usr/local/lib/sot/seed.py <<'PY'
#!/usr/bin/env python3
"""Record Kestrel Water's network in NetBox as it stood on Sunday night. Safe to run again (looks before it creates).
Uses the lab's bootstrap token (the superuser's, made with the database image), not the nightly job's."""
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
ensure(nb.dcim.device_roles, {"slug": "edge-router"}, name="Edge router", color="ff9800")
north = ensure(nb.dcim.sites, {"slug": "north-works"}, name="North Works", status="active")
south = ensure(nb.dcim.sites, {"slug": "south-reservoir"}, name="South Reservoir", status="active")
for p, status, desc in [("192.168.0.0/24", "active", "lab LAN"), ("10.0.0.0/24", "container", "router links"),
                        ("10.255.0.0/24", "container", "router loopbacks"), ("10.0.0.0/31", "active", "r1-r2 link"),
                        ("10.0.0.2/31", "active", "r1-r3 link"), ("10.0.0.4/31", "active", "r2-r3 link")]:
    ensure(nb.ipam.prefixes, {"prefix": p}, status=status, description=desc)

staging = ensure(nb.ipam.vrfs, {"name": "staging"}, enforce_unique=False,
                 description="lab staging area for planned links")
ROUTERS = {"r1": (north, core), "r2": (north, core), "r3": (south, core)}
ADDR = {
    "r1": {"lo": "10.255.0.1/32", "eth1": "192.168.0.1/24", "eth2": "10.0.0.0/31", "eth3": "10.0.0.2/31"},
    "r2": {"lo": "10.255.0.2/32", "eth1": "192.168.0.2/24", "eth2": "10.0.0.1/31", "eth3": "10.0.0.4/31"},
    "r3": {"lo": "10.255.0.3/32", "eth1": "192.168.0.3/24", "eth2": "10.0.0.3/31", "eth3": "10.0.0.4/31"},
}
DESC = {("r1", "eth2"): "to r2", ("r1", "eth3"): "to r3", ("r2", "eth2"): "to r1", ("r2", "eth3"): "to r3",
        ("r3", "eth2"): "to r1", ("r3", "eth3"): "to r2"}
for name, (site, role) in ROUTERS.items():
    dev = ensure(nb.dcim.devices, {"name": name}, site=site.id, role=role.id, device_type=dtype.id,
                 platform=platform.id, status="active")
    for ifname in ("lo", "eth1", "eth2", "eth3"):
        extra = {"type": "virtual", "description": "loopback, OSPF router ID"} if ifname == "lo" else \
            {"type": "1000base-t", "mgmt_only": ifname == "eth1",
             "description": "management, to sw1" if ifname == "eth1" else DESC[(name, ifname)]}
        iface = nb.dcim.interfaces.get(device_id=dev.id, name=ifname) or \
            nb.dcim.interfaces.create(device=dev.id, name=ifname, **extra)
        if not nb.ipam.ip_addresses.get(interface_id=iface.id):
            fields = {"vrf": staging.id} if (name, ifname) == ("r3", "eth3") else {}
            ip = nb.ipam.ip_addresses.create(address=ADDR[name][ifname], status="active",
                                             assigned_object_type="dcim.interface", assigned_object_id=iface.id,
                                             **fields)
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
open("/run/sot-seeded", "w").write("ok\n")
PY
cat > /etc/systemd/system/sot-seed.service <<'UNIT'
[Unit]
Description=Record Kestrel Water's network in NetBox (sot-troubleshooting)
ConditionPathExists=!/run/sot-seeded

[Service]
Type=oneshot
ExecStart=/opt/pyite/venv/bin/python3 /usr/local/lib/sot/seed.py
TimeoutStartSec=600
UNIT
systemctl daemon-reload
systemctl start --no-block sot-seed.service

# --- a helper for the Tests panel: NetBox next to the routers
cat > /usr/local/bin/sot-compare <<'SH'
#!/bin/sh
# sot-compare: for each router, the role and addresses NetBox records (bootstrap token, read only here), and the
# addresses the router has, side by side
T=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
for r in r1 r2 r3; do
  echo "== $r  role in NetBox: $(curl -s -m 5 -H "Authorization: Bearer $T" "http://netbox/api/dcim/devices/?name=$r" | jq -r '.results[0].role.slug')"
  echo "   NetBox:  $(curl -s -m 5 -H "Authorization: Bearer $T" "http://netbox/api/ipam/ip-addresses/?device=$r&limit=0" \
    | jq -r '[.results[] | "\(.assigned_object.name) \(.address)"] | sort | join(", ")')"
  echo "   router:  $(ssh 192.168.0.${r#r} ip -j addr show 2>/dev/null | jq -r '[.[] | select(.ifname != "eth0") | .ifname as $i
    | .addr_info[] | select(.family == "inet" and .local != "127.0.0.1") | "\($i) \(.local)/\(.prefixlen)"] | sort | join(", ")')"
done
SH
chmod +x /usr/local/bin/sot-compare
