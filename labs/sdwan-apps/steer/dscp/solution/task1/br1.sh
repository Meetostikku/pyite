# Classify by DSCP: a packet from either LAN marked EF puts its flow in the voice class (ct mark 0x10);
# every LAN packet then takes its flow's mark (meta mark), and mark 0x10 is looked up in table 100,
# whose default route is the tunnel over the private WAN.
nft add table inet steer
nft add chain inet steer classify '{ type filter hook prerouting priority mangle; }'
nft list chain inet steer classify | grep -q 'ip dscp ef' || \
  nft add rule inet steer classify iifname '{ "eth1", "eth5" }' ip dscp ef ct mark set 0x10 counter
nft add chain inet steer restore '{ type filter hook prerouting priority mangle + 10; }'
nft list chain inet steer restore | grep -q 'meta mark set ct mark' || \
  nft add rule inet steer restore iifname '{ "eth1", "eth5" }' meta mark set ct mark
ip route replace default dev wgm table 100
ip rule show | grep -q 'fwmark 0x10 lookup 100' || ip rule add fwmark 0x10 table 100 priority 100
true
