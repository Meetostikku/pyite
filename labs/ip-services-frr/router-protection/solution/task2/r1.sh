# r1, Task 2: the full infrastructure ACL. Allow what r1 needs, from whom; drop the rest.
nft delete table inet iacl 2>/dev/null
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 179 ip saddr 10.0.1.1 counter accept comment "BGP: isp"
    ip protocol ospf ip saddr 10.0.2.0/31 counter accept comment "OSPF: core link"
    ip protocol icmp counter accept comment "ICMP: anyone"
    counter comment "drop all else"
  }
}
NFT
