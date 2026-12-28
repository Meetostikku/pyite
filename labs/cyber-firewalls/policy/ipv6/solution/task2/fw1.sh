# fw1 itself gets a default-deny input chain that still lets in what RFC 4890 4.4.1 says it must not drop:
# Neighbor Discovery and the ICMPv6 error messages
f=/root/policy/fw1.nft
cat > /root/policy/fw1-local.nft <<'NFT'
#!/usr/sbin/nft -f
# Traffic to fw1 itself (the input hook). Load with: nft -f /root/policy/fw1-local.nft
table inet fw_local
delete table inet fw_local
table inet fw_local {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, nd-router-advert } ip6 hoplimit 255 counter accept comment "RFC 4890 4.4.1 Neighbor Discovery"
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } counter accept comment "RFC 4890 4.4.1 errors"
    iifgroup "mgmt" tcp dport 22 accept comment "SSH from the management zone, owner ops"
    iifgroup "mgmt" icmp type echo-request accept comment "ping from the management zone, owner ops"
    icmpv6 type echo-request accept comment "RFC 4890 4.4.1 connectivity checks"
    counter comment "deny input"
  }
}
NFT
nft -c -f $f && nft -c -f /root/policy/fw1-local.nft && nft -f $f && nft -f /root/policy/fw1-local.nft
