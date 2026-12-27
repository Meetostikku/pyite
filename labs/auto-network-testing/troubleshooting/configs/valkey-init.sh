# valkey: interface settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip addr add 192.168.0.22/24 dev eth1
ip link set eth1 mtu 1500 up
for i in 1 2 3 4 5 6 7 8 9 10; do valkey-cli config set requirepass nb-cache-lab-pw >/dev/null 2>&1 && break; sleep 1; done; echo nb-cache-lab-pw > /run/pyite-valkey-pw
