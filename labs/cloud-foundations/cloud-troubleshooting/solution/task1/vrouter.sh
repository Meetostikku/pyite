# Ticket 1: associate the batch subnet (batch1's port eth5) with the private route table, the one with
# the NAT gateway. The main route table itself stays without a route to the Internet.
ip rule del pref 105 2>/dev/null
ip rule add pref 105 iif eth5 lookup rt-private
