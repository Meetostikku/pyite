# Task 3: branch 2 may ask the PoP's resolver and nobody else: DNS (53) and DNS over TLS or QUIC (853) to any other
# server is dropped and counted; the old rule that let it ask the lab's DNS server directly goes
nft list counters table inet fwaas | grep -q br2_dns_bypass || nft add counter inet fwaas br2_dns_bypass
nft list chain inet fwaas site_br2 | grep -q br2_dns_bypass || \
  nft insert rule inet fwaas site_br2 ip daddr != 10.255.53.2 meta l4proto '{ tcp, udp }' th dport '{ 53, 853 }' counter name br2_dns_bypass drop
h=$(nft -a list chain inet fwaas site_br2 | sed -n 's/.*ip daddr 192\.0\.2\.53 udp dport 53 .*# handle \([0-9]*\)$/\1/p')
[ -z "$h" ] || nft delete rule inet fwaas site_br2 handle "$h"
