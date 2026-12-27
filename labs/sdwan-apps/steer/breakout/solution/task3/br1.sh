# The guest segment (eth6) gets a table of its own: a way out of the broadband and nothing else. The company's
# addresses are prohibited in it, so a guest's packet to 10.x is refused at br1 instead of following the
# main table into the tunnels. NAT already covers 10.1.0.0/16, the guest segment included.
ip route replace default via 203.0.113.1 dev eth3 table 210
ip route replace prohibit 10.0.0.0/8 table 210
ip rule show | grep -q 'iif eth6 lookup 210' || ip rule add iif eth6 table 210 priority 210
true
