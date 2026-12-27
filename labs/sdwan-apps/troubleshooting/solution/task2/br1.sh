# The breakout NAT rule had been narrowed to two addresses (video and docs), so payroll's packets left the
# broadband with the laptop's private source address and no reply could come back. The rule is back to
# "everything from the branch's LANs that leaves by eth3".
nft flush chain ip breakout post
nft add rule ip breakout post oifname "eth3" ip saddr 10.1.0.0/16 counter masquerade
conntrack -D -d 192.0.2.18 >/dev/null 2>&1
true
