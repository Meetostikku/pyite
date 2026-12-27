# Ticket 1: the RADIUS servers' packet filter took RADIUS from the switch network only, so r1's requests
# (from 10.60.0.1) were dropped before FreeRADIUS saw them; r1's address is added to the accepted sources
sed -i 's/ip saddr { 127.0.0.1, 10.60.1.0\/24 } accept/ip saddr { 127.0.0.1, 10.60.0.1, 10.60.1.0\/24 } accept/' /etc/nftables-harbor.nft
nft -f /etc/nftables-harbor.nft
nft list chain inet harbor input
