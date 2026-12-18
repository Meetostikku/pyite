# ws1: a workstation in the office. Its people have the same user numbers as on nas1; their homes live on nas1.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
ip route del default dev eth0 2>/dev/null || true
ip addr add 192.168.29.21/24 dev eth1; ip link set eth1 up
groupadd -g 2000 projects
useradd -M -d /home/alice -u 1001 -s /bin/bash -G projects alice; useradd -M -d /home/bob -u 1002 -s /bin/bash -G projects bob
useradd -m -u 1004 -s /bin/bash carol
true
