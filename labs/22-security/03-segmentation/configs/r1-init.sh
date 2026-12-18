# r1 starts with no filter at all: every VLAN can reach every other one
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
