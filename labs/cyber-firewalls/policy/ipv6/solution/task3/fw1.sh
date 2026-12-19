# Type 0 routing headers (deprecated by RFC 5095) are dropped, through fw1 and to it
f=/root/policy/fw1.nft
grep -q 'RFC 5095' $f || \
  sed -i '/^    type filter hook forward priority filter; policy drop;$/a\    rt type 0 counter drop comment "RH0, deprecated by RFC 5095"' $f
grep -q 'RFC 5095' /root/policy/fw1-local.nft || \
  sed -i '/^    type filter hook input priority filter; policy drop;$/a\    rt type 0 counter drop comment "RH0, deprecated by RFC 5095"' /root/policy/fw1-local.nft
nft -c -f $f && nft -c -f /root/policy/fw1-local.nft && nft -f $f && nft -f /root/policy/fw1-local.nft
