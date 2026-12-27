#!/bin/bash
# azvm: a VM in Azure's hub virtual network vnet-hub (10.30.0.0/16), subnet workload 10.30.1.0/24, where the
# meter-analytics service runs. Its default gateway is the subnet's first address, 10.30.1.1, which Azure reserves
# for it; MTU 1500, Azure's default. Its DNS server is 168.63.129.16, the address where Azure answers a VM's DNS
# queries (vnet-hub uses Azure-provided DNS); azdns plays it in this lab.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.1.10/24 dev eth1
ip route replace default via 10.30.1.1 dev eth1
printf 'nameserver 168.63.129.16\noptions timeout:2 attempts:2\n' > /etc/resolv.conf
