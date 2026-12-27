#!/bin/sh
# ap1: the office access point. eth1 is a trunk to sw1. Each SSID is bridged to its own VLAN:
# br10 (eth1.10, staff), br20 (eth1.20, devices), br40 (eth1.40, kept for legacy devices by the plan).
# ap1's own address is on the server VLAN (30), where it reaches the RADIUS server. The radio appears
# after deploy, so hostapd is started by ap1-radios.sh.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 up
for v in 10 20 40; do
  ip link add link eth1 name eth1.$v type vlan id $v 2>/dev/null || true
  ip link add br$v type bridge 2>/dev/null || true
  ip link set eth1.$v master br$v
  ip link set eth1.$v up; ip link set br$v up
done
ip link add link eth1 name eth1.30 type vlan id 30 2>/dev/null || true
ip link set eth1.30 up
ip addr add 192.168.30.30/24 dev eth1.30
ip route add default via 192.168.30.1 2>/dev/null || true
mkdir -p /etc/hostapd /root/wifi-plan
# The office's wireless plan and its risk register (the story's documents).
cat > /root/wifi-plan/README.txt <<'PLAN'
Office wireless plan (network team), as of the WPA3 upgrade

SSID            security                                   VLAN  who
pyite-staff     WPA2-Enterprise, 802.1X/PEAP to radius     10    staff laptops (alice)
pyite-devices   WPA3-Personal: SAE only, PMF required      20    office devices (laptop2, printers)
(reserved)      VLAN 40 and 192.168.40.0/24 are kept for   40    devices that cannot do WPA3,
                legacy devices: r1 lets VLAN 40 reach            only with a written risk entry
                srv1's web service only                          in risks.txt

Rules
- pyite-devices stays WPA3-only with PMF required. No transition mode on it.
- Anything that can't do WPA3 goes on its own SSID in VLAN 40, never on VLAN 20, and gets an entry in
  risks.txt (what, why, until when, who owns it).
- radius and its configuration belong to the identity team (change records in /root/changes.txt on radius).
  Read it; don't change it.
- ap1's RADIUS settings are on ap1, in /etc/hostapd/ap1.conf.
PLAN
cat > /root/wifi-plan/risks.txt <<'RISK'
Risk register: office wireless
(one entry per accepted risk: what, why, until when, owner)

R-01  pyite-staff uses PEAP with a password inside. Mitigation: every laptop checks the server
      certificate (ca_cert, domain_suffix_match=radius.lab). Until: EAP-TLS rollout. Owner: identity team.
RISK
