# Task 1: az-nva becomes a stateful firewall: forward what belongs to a connection it saw start, drop (and
# count) a packet conntrack can't place in one
nft -f - <<'NFT'
table inet nva
delete table inet nva
table inet nva {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state invalid counter drop comment "not part of a connection this NVA saw start"
  }
}
NFT
