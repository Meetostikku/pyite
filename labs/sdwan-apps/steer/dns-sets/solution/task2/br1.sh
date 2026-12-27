# New flows from the staff LAN to an address in the set are the SaaS class (ct mark 0x20); mark 0x20 is
# looked up in table 200, whose default route is (for now) the tunnel over the Internet to head office.
nft list chain inet steer classify | grep -q '@saas_v4' || \
  nft add rule inet steer classify iifname "eth1" ct state new ip daddr @saas_v4 ct mark set 0x20 counter
ip route replace default dev wgi table 200
ip rule show | grep -q 'fwmark 0x20 lookup 200' || ip rule add fwmark 0x20 table 200 priority 200
true
