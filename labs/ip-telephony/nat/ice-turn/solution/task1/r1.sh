# Task 1: the head office firewall on r1: from the Internet, only SIP to the PBX and STUN/TURN to the edge server
nft -f - <<'NFT'
table ip office
delete table ip office
table ip office {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state established,related accept
    iifname "eth1" ip daddr 10.0.10.10 udp dport 5060 accept comment "SIP to the PBX"
    iifname "eth1" ip daddr 10.0.20.10 udp dport 3478 accept comment "STUN and TURN to the edge server"
    iifname "eth1" counter drop comment "anything else new from the Internet: dropped"
  }
}
NFT
