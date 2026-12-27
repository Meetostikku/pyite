#!/bin/bash
# sensor: the security team's network sensor in vpc-web (subnet tools-a): a traffic mirror target, with tcpdump and Suricata (an intrusion detection system), with the private address its network interface has in the API (10.30.9.10/24). The VPC router
# answers for 10.30.9.1, the subnet's router address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.9.10/24 dev eth1
ip route replace default via 10.30.9.1 dev eth1

# the sensor as the series left it: the VXLAN device and Suricata
# --- traffic-mirroring, task3 ---
# Task 3: a VXLAN device that takes the copies apart. It listens on UDP 4789 on eth1's address and hands every
# packet with VNI 4242 over, without its outer headers, as a frame arriving on mirror0. nolearning: it only
# receives, so it keeps no table of where the inner addresses live.
ip link show mirror0 >/dev/null 2>&1 || \
  ip link add mirror0 type vxlan id 4242 dstport 4789 local 10.30.9.10 dev eth1 nolearning
ip link set mirror0 up

# --- traffic-mirroring, task4 ---
# Task 4: Suricata on eth1, reading the mirror copies only (a BPF filter on UDP 4789), with one local rule: an
# alert on any HTTP request whose path starts with /admin. Suricata takes the VXLAN header off itself (its
# VXLAN decoder is on by default, on UDP 4789). -D runs it in the background; one already running is stopped
# first and given time to exit (it removes its pid file as it goes).
mkdir -p /etc/suricata/rules /var/log/suricata
cat > /etc/suricata/rules/mirror.rules <<'RULES'
alert http any any -> any any (msg:"PYITE request for /admin on the payment site"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:attempted-recon; sid:1000201; rev:1;)
RULES
echo 'udp dst port 4789' > /etc/suricata/mirror.bpf
pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single \
  -S /etc/suricata/rules/mirror.rules -F /etc/suricata/mirror.bpf -D

