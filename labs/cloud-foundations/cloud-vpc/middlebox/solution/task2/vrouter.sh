# Task 2: a route more specific than the local route. rt-public sends the private subnet to the
# appliance, and rule 5 makes the public subnet's VM ports (web1 eth1, lb eth3) read rt-public before
# the local route; suppress_prefixlength 0 ignores rt-public's default route there, so only routes
# longer than /0 can win over the VPC's own. The NAT gateway's port (eth2) keeps the plain path.
ip route replace 10.20.2.0/24 via 10.20.3.10 dev eth7 table rt-public
for i in 1 3; do
  ip rule del pref 5 iif eth$i 2>/dev/null
  ip rule add pref 5 iif eth$i lookup rt-public suppress_prefixlength 0
done
# The appliance forwards packets whose source is not its own address: turn the check off for its port
nft add element inet vpc srcdst_check_off '{ "eth7" }'
