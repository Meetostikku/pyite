# Trust EF only from the phones' own segment (eth5): on the staff LAN (eth1) an EF mark is set back to the
# default, before the classifier reads it. Flows that already had the voice mark keep it until their
# conntrack entry goes, so the laptop's running upload is deleted from the table once.
nft add chain inet steer trust '{ type filter hook prerouting priority mangle - 10; }'
nft list chain inet steer trust | grep -q 'dscp set cs0' || \
  nft add rule inet steer trust iifname "eth1" ip dscp ef ip dscp set cs0 counter
conntrack -D -s 10.1.0.10 -p udp >/dev/null 2>&1
true
