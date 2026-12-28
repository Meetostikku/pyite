# A second administrator host, 192.168.6.20, gets SSH: one element in one object, then one atomic reload
grep -q '192.168.6.20 . 22' /root/policy/fw1.nft || \
  sed -i 's/elements = { 192.168.6.10 . 22 }/elements = { 192.168.6.10 . 22, 192.168.6.20 . 22 }/' /root/policy/fw1.nft
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
