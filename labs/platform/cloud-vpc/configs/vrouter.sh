# vrouter: the VPC's implicit router. In a real cloud this is software in every hypervisor (AWS Nitro,
# Azure's Virtual Filtering Platform, Google's Andromeda); here it is one Linux box with one port per
# VM network interface:  eth1 web1, eth2 natgw, eth3 lb, eth4 app1, eth5 app2, eth6 internet gateway.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0
ip route del default 2>/dev/null || true              # nothing leaves through the management network
for i in 1 2 3 4 5 6; do
  ip link set eth$i address 02:00:00:00:fe:0$i
  ip link set eth$i up
  sysctl -qw net.ipv4.conf.eth$i.send_redirects=0
  sysctl -qw net.ipv4.neigh.eth$i.proxy_delay=0          # answer proxy ARP at once (Linux waits up to 0.8 s by default)
done

# Public subnet 10.20.1.0/24: the router owns .1 on every VM port, knows each VM as a /32
# behind its own port, and answers ARP for the others (proxy ARP). No two VMs share a link.
for p in eth1:10.20.1.10 eth2:10.20.1.20 eth3:10.20.1.30; do
  dev=${p%%:*}; vm=${p#*:}
  ip addr replace 10.20.1.1/32 dev $dev
  ip route replace $vm/32 dev $dev
  sysctl -qw net.ipv4.conf.$dev.proxy_arp=1
done
# Private subnet 10.20.2.0/24 (app1 on eth4, app2 on eth5): not built yet

# The VPC's local route: 10.20.0.0/16 always resolves in the main table, before any subnet's
# route table. An address nobody holds is dropped.
ip route replace blackhole 10.20.0.0/16
ip addr replace 10.20.255.0/31 dev eth6               # attachment to the internet gateway
grep -q rt-main /etc/iproute2/rt_tables 2>/dev/null || { mkdir -p /etc/iproute2; printf '100\trt-main\n101\trt-public\n102\trt-private\n' >> /etc/iproute2/rt_tables; }
ip rule del pref 10 2>/dev/null; ip rule add pref 10 to 10.20.0.0/16 lookup main
# Every subnet starts associated with the main route table (rt-main), which has no default route
for i in 1 2 3 4 5; do
  ip rule del pref 10$i 2>/dev/null; ip rule add pref 10$i iif eth$i lookup rt-main
  ip rule del pref 90$i 2>/dev/null; ip rule add pref 90$i iif eth$i blackhole
done

# The source/destination check: a VM may only send from an address the cloud assigned to its
# network interface. The NAT gateway's port (eth2) is exempt, as a managed NAT gateway is.
nft -f - <<'NFT'
table inet vpc
delete table inet vpc
table inet vpc {
  set vm_ports { type ifname; elements = { "eth1", "eth2", "eth3", "eth4", "eth5" } }
  set srcdst_check_off { type ifname; elements = { "eth2" } }
  set eni_addrs {
    type ifname . ipv4_addr
    elements = { "eth1" . 10.20.1.10, "eth2" . 10.20.1.20, "eth3" . 10.20.1.30,
                 "eth4" . 10.20.2.10, "eth5" . 10.20.2.11 }
  }
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    iifname @vm_ports iifname != @srcdst_check_off iifname . ip saddr != @eni_addrs counter drop comment "source/destination check"
  }
}
NFT
