# r1, Task 3: police echo requests to r1, with a class of their own for the operations network.
# The ping rules come before the conntrack rule: conntrack counts a ping's later echo requests as
# part of an established "connection", which would let a flood skip the limit.
nft delete table inet iacl 2>/dev/null
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    icmp type echo-request ip saddr 192.168.10.0/24 counter accept comment "ping: operations network"
    icmp type echo-request limit rate 20/second burst 20 packets counter accept comment "ping: everyone else, 20 a second"
    icmp type echo-request counter drop comment "ping: over the limit"
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 179 ip saddr 10.0.1.1 counter accept comment "BGP: isp"
    ip protocol ospf ip saddr 10.0.2.0/31 counter accept comment "OSPF: core link"
    ip protocol icmp counter accept comment "other ICMP: anyone"
    counter comment "drop all else"
  }
}
NFT
