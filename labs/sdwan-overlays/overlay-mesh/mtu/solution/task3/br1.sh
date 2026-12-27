# Task 3: clamp the MSS in every TCP handshake this edge forwards to the MTU of the route it takes
nft add table inet mss
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }'
nft flush chain inet mss forward
nft add rule inet mss forward tcp flags syn counter tcp option maxseg size set rt mtu
