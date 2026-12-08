# Task 1: build the private subnet 10.20.2.0/24 the cloud way: .1 on each VM port, a /32 per VM, proxy ARP
for p in eth4:10.20.2.10 eth5:10.20.2.11; do
  dev=${p%%:*}; vm=${p#*:}
  ip addr replace 10.20.2.1/32 dev $dev
  ip route replace $vm/32 dev $dev
  sysctl -qw net.ipv4.conf.$dev.proxy_arp=1
done
