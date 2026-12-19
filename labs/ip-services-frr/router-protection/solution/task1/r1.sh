# r1, Task 1: SSH only from the operations network, on the input hook (traffic addressed to r1)
nft delete table inet iacl 2>/dev/null
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy accept;
    iif lo accept
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 22 counter drop comment "SSH: everyone else"
  }
}
NFT
