#!/bin/bash
# ctl: the controller you write Python on. Python 3, Netmiko, Nornir, requests and ncclient are in the image
# (pyite/auto); this script gives ctl its address on the management LAN and the files the labs start from.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /root/py/basics /root/py/ssh /root/py/api /root/py/scale /root/py/netconf

# The routers this team looks after: the data every lab of the series reads.
cat > /root/py/routers.json <<'JSON'
{
  "site": "lab",
  "routers": [
    {"name": "r1", "platform": "frr", "mgmt_ip": "192.168.0.1", "asn": 65001, "status": "installed", "peers": ["r2", "srl1"]},
    {"name": "r2", "platform": "frr", "mgmt_ip": "192.168.0.2", "asn": 65002, "status": "installed", "peers": ["r1", "srl1"]},
    {"name": "srl1", "platform": "srlinux", "mgmt_ip": "192.168.0.3", "asn": 65003, "status": "installed", "peers": ["r1", "r2"]},
    {"name": "r4", "platform": "frr", "mgmt_ip": "192.168.0.4", "asn": 65004, "status": "planned", "peers": []}
  ]
}
JSON

# Logins, kept out of the scripts. Test credentials for this lab series only: netops is the account
# configs/router-init.sh makes on r1 and r2; admin / NokiaSrl1! is containerlab's default SR Linux login.
cat > /root/py/secrets.json <<'JSON'
{
  "frr": {"username": "netops", "password": "netops-lab-pw"},
  "srlinux": {"username": "admin", "password": "NokiaSrl1!"}
}
JSON
chmod 600 /root/py/secrets.json

# py-scale: a Nornir project that knows only r1 so far
cat > /root/py/scale/config.yaml <<'YAML'
# Nornir's settings: where the inventory is, and how many hosts to work on at once
inventory:
  plugin: SimpleInventory
  options:
    host_file: hosts.yaml
    group_file: groups.yaml
    defaults_file: defaults.yaml
runner:
  plugin: threaded
  options:
    num_workers: 10
YAML
cat > /root/py/scale/defaults.yaml <<'YAML'
# what every host has unless its group or the host itself says otherwise
connection_options:
  netmiko:
    extras:
      conn_timeout: 5
YAML
cat > /root/py/scale/groups.yaml <<'YAML'
# one group per kind of router: the platform and the login are the same for all of its members
frr:
  platform: linux
  username: netops
srlinux:
  platform: nokia_srl
  username: admin
YAML
cat > /root/py/scale/hosts.yaml <<'YAML'
# every router Nornir works on: its address, its group, and data of our own
r1:
  hostname: 192.168.0.1
  groups: [frr]
  data:
    status: installed
YAML
