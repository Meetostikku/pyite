# The set the classifier fills, the rule that classifies by it, and the listener that lets ids fill it
nft add set inet steer sni_v4 '{ type ipv4_addr; flags timeout; timeout 10m; }'
nft list chain inet steer classify | grep -q '@sni_v4' || \
  nft add rule inet steer classify iifname "eth1" ct state new ip daddr @sni_v4 ct mark set 0x20 counter
echo sni_v4 > /etc/sni-sets.conf
sni-sets start >/dev/null
true
