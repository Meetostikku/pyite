#!/bin/sh
# gw: the wired gateway. It routes between the staff Wi-Fi, the guest Wi-Fi and the server LAN, and hands
# out DHCP leases (dnsmasq, DHCP only: port=0 turns its DNS server off). Guest isolation is added in the
# guest lab's solution; here the firewall is open so the wpa2 and wpa3 labs just work.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1
ip addr add 192.168.10.1/24 dev eth1    # staff Wi-Fi gateway
ip addr add 192.168.30.1/24 dev eth2    # server LAN
ip addr add 192.168.20.1/24 dev eth3    # guest Wi-Fi gateway
ip link set eth1 up; ip link set eth2 up; ip link set eth3 up
# dnsmasq matches each range to the interface whose subnet it is on, and offers that interface's
# own address (.1) as the router. eth1 -> staff range, eth3 -> guest range.
cat > /etc/dnsmasq.conf <<'C'
port=0
interface=eth1
interface=eth3
bind-interfaces
dhcp-range=192.168.10.100,192.168.10.200,255.255.255.0,1h
dhcp-range=192.168.20.100,192.168.20.200,255.255.255.0,1h
dhcp-host=laptop1,192.168.10.50
dhcp-host=phone,192.168.20.50
dhcp-host=tablet,192.168.20.51
C
dnsmasq -C /etc/dnsmasq.conf
