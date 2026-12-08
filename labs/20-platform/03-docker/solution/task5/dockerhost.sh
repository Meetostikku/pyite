#!/usr/bin/env bash
set -euo pipefail
docker network inspect lan50 >/dev/null 2>&1 || docker network create -d macvlan \
  --subnet 192.168.50.0/24 --gateway 192.168.50.100 -o parent=eth1 lan50 >/dev/null
docker inspect mv >/dev/null 2>&1 || docker run -d --name mv --hostname mv --network lan50 --ip 192.168.50.20 pyite/tiny >/dev/null
docker network inspect vlan60 >/dev/null 2>&1 || docker network create -d ipvlan \
  --subnet 192.168.60.0/24 --gateway 192.168.60.100 -o parent=eth1.60 -o ipvlan_mode=l2 vlan60 >/dev/null
docker inspect iv >/dev/null 2>&1 || docker run -d --name iv --hostname iv --network vlan60 --ip 192.168.60.20 pyite/tiny >/dev/null
docker start mv iv >/dev/null
