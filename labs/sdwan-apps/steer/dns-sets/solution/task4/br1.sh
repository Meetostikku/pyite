# Refresh saas_v4 from the traffic: a packet from the staff LAN to an address already in the set starts its
# timer again, so an address in use never expires; one nobody uses goes after the set's 10 minutes.
nft list chain inet steer classify | grep -q 'update @saas_v4' || \
  nft add rule inet steer classify iifname "eth1" ip daddr @saas_v4 update @saas_v4 '{ ip daddr }'
true
