# Task 1: a network ACL on the private subnet, written the way you'd write a security group.
# Stateless: no ct state anywhere. Rules are checked in number order; the first match decides.
nft -f - <<'NFT'
table inet vpc {
  set private_ports { type ifname; elements = { "eth4", "eth5" } }
  chain nacl_private_in { }
  chain nacl_private_out { }
  chain nacl {
    type filter hook forward priority filter - 10; policy accept;
  }
}
NFT
nft flush chain inet vpc nacl
nft add rule inet vpc nacl iifname @private_ports oifname @private_ports accept comment '"inside the subnet: no ACL"'
nft add rule inet vpc nacl oifname @private_ports jump nacl_private_in
nft add rule inet vpc nacl iifname @private_ports jump nacl_private_out
nft flush chain inet vpc nacl_private_in
nft add rule inet vpc nacl_private_in ip saddr 10.20.1.0/24 tcp dport 8080 counter accept comment '"rule 100: TCP 8080 from the public subnet"'
nft add rule inet vpc nacl_private_in counter drop comment '"rule *: deny"'
nft flush chain inet vpc nacl_private_out
nft add rule inet vpc nacl_private_out tcp dport 8080 counter accept comment '"rule 100: TCP 8080 to anywhere"'
nft add rule inet vpc nacl_private_out counter drop comment '"rule *: deny"'
