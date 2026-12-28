# Task 1: branch 2's firewall policy at the PoP lets its DNS reach the PoP's resolver (TCP and UDP port 53)
nft list chain inet fwaas site_br2 | grep -q '10.255.53.2' || \
  nft insert rule inet fwaas site_br2 ip daddr 10.255.53.2 meta l4proto '{ tcp, udp }' th dport 53 counter name br2_allowed accept
