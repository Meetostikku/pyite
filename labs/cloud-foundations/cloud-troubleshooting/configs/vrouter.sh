# vrouter: VPC A's implicit router (10.20.0.0/16), as platform-cloud-vpc built it, with three subnets,
# three route tables, the NAT gateway, the security group sg-app and a peering connection to VPC B.
# In a real cloud this is software in every hypervisor; here it is one Linux box with one port per VM
# network interface:
#   eth1 web1, eth2 natgw (public 10.20.1.0/24), eth3 app1, eth4 app2 (private 10.20.2.0/24),
#   eth5 batch1 (batch 10.20.3.0/24), eth6 internet gateway, eth7 pcx-ab (peering with VPC B)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0
ip route del default 2>/dev/null || true              # nothing leaves through the management network
for i in 1 2 3 4 5 6 7; do
  ip link set eth$i address 02:00:00:00:fe:0$i
  ip link set eth$i up
  sysctl -qw net.ipv4.conf.eth$i.send_redirects=0
  sysctl -qw net.ipv4.neigh.eth$i.proxy_delay=0          # answer proxy ARP at once
done

# Subnets: the router owns .1 on every VM port, knows each VM as a /32 behind its own port, and
# answers ARP for the others (proxy ARP). No two VMs share a link.
for p in eth1:10.20.1.10:10.20.1.1 eth2:10.20.1.20:10.20.1.1 eth3:10.20.2.10:10.20.2.1 \
         eth4:10.20.2.11:10.20.2.1 eth5:10.20.3.10:10.20.3.1; do
  dev=${p%%:*}; rest=${p#*:}; vm=${rest%%:*}; gw=${rest#*:}
  ip addr replace $gw/32 dev $dev
  ip route replace $vm/32 dev $dev
  sysctl -qw net.ipv4.conf.$dev.proxy_arp=1
done

# The VPC's local route: 10.20.0.0/16 always resolves in the main table, before any subnet's route
# table. An address nobody holds is dropped.
ip route replace blackhole 10.20.0.0/16
ip addr replace 10.20.255.0/31 dev eth6               # attachment to the internet gateway
ip addr replace 10.255.12.0/31 dev eth7               # pcx-ab, the peering connection with VPC B
grep -q rt-main /etc/iproute2/rt_tables 2>/dev/null || { mkdir -p /etc/iproute2; printf '100\trt-main\n101\trt-public\n102\trt-private\n' >> /etc/iproute2/rt_tables; }
ip rule del pref 10 2>/dev/null; ip rule add pref 10 to 10.20.0.0/16 lookup main

# Route tables (ip route show table <name> lists each one).
ip route replace default via 10.20.255.1 dev eth6 table rt-public
ip route replace default via 10.20.1.20 dev eth2 onlink table rt-private
ip route replace 10.30.0.0/16 via 10.255.12.1 dev eth7 table rt-private

# Associations: each VM port looks up one route table (ip rule show lists them); anything left falls
# to a blackhole.
for a in 1:rt-public 2:rt-public 3:rt-private 4:rt-private 5:rt-main; do
  i=${a%%:*}; t=${a#*:}
  ip rule del pref 10$i 2>/dev/null; ip rule add pref 10$i iif eth$i lookup $t
  ip rule del pref 90$i 2>/dev/null; ip rule add pref 90$i iif eth$i blackhole
done

# The source/destination check (the NAT gateway's port eth2 is exempt), the security group sg-app on
# app1 and app2's ports, the public subnet's network ACL (stateless, rules in number order, the
# first match decides) and the peering connection's rule: only VPC A to VPC B and back.
nft -f - <<'NFT'
table inet vpc
delete table inet vpc
table inet vpc {
  set vm_ports { type ifname; elements = { "eth1", "eth2", "eth3", "eth4", "eth5" } }
  set srcdst_check_off { type ifname; elements = { "eth2" } }
  set eni_addrs {
    type ifname . ipv4_addr
    elements = { "eth1" . 10.20.1.10, "eth2" . 10.20.1.20, "eth3" . 10.20.2.10,
                 "eth4" . 10.20.2.11, "eth5" . 10.20.3.10 }
  }
  set sg_web_members { type ipv4_addr; elements = { 10.20.1.10 } }
  set sg_app_members { type ipv4_addr; elements = { 10.20.2.10, 10.20.2.11 } }
  set sg_app_ports { type ifname; elements = { "eth3", "eth4" } }
  set peering_links { type ifname; elements = { "eth7" } }
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    iifname @vm_ports iifname != @srcdst_check_off iifname . ip saddr != @eni_addrs counter drop comment "source/destination check"
  }
  chain sg_app_in {
    ct state established,related accept
    ip saddr @sg_app_members tcp dport 8080 accept comment "inbound rule 1: TCP 8080"
    counter drop comment "no rule allows it"
  }
  set public_ports { type ifname; elements = { "eth1", "eth2" } }
  chain nacl_public_in {
    ip saddr 203.0.113.16/28 counter drop comment "rule 90: deny all from 203.0.113.16/28"
    ip saddr 10.20.0.0/16 counter accept comment "rule 100: all traffic from 10.20.0.0/16"
    tcp dport 8080 counter accept comment "rule 110: TCP 8080 from 0.0.0.0/0"
    tcp dport 1024-65535 counter accept comment "rule 120: TCP 1024-65535 from 0.0.0.0/0"
    counter drop comment "rule *: deny"
  }
  chain nacl_public_out {
    ip daddr 10.20.0.0/16 counter accept comment "rule 100: all traffic to 10.20.0.0/16"
    tcp dport 8080 counter accept comment "rule 110: TCP 8080 to 0.0.0.0/0"
    tcp dport 1024-65535 counter accept comment "rule 120: TCP 1024-65535 to 0.0.0.0/0"
    counter drop comment "rule *: deny"
  }
  chain nacl {
    type filter hook forward priority filter - 10; policy accept;
    iifname @public_ports oifname @public_ports accept comment "inside the subnet: no ACL"
    oifname @public_ports jump nacl_public_in
    iifname @public_ports jump nacl_public_out
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname @peering_links ip daddr != 10.20.0.0/16 counter drop comment "peering is not transitive: not for this VPC"
    oifname @peering_links ip saddr != 10.20.0.0/16 counter drop comment "peering is not transitive: not from this VPC"
    oifname @sg_app_ports jump sg_app_in
  }
}
NFT
