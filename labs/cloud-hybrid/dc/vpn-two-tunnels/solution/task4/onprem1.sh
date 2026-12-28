#!/bin/sh
# Task 4: clamp TCP's maximum segment size on SYNs leaving by either tunnel
nft add table inet mss 2>/dev/null
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }' 2>/dev/null
nft flush chain inet mss forward
nft add rule inet mss forward oifname '"tunnel1"' tcp flags syn tcp option maxseg size set 1398
nft add rule inet mss forward oifname '"tunnel2"' tcp flags syn tcp option maxseg size set 1398
