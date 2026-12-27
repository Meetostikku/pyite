#!/bin/sh
# Task 2: what Azure's VPN gateway does on its own: clamp TCP's maximum segment size to 1360 in both directions, on
# SYNs that enter by a tunnel and on SYNs that leave by one
nft add table inet azure-mss 2>/dev/null
nft 'add chain inet azure-mss forward { type filter hook forward priority mangle; policy accept; }' 2>/dev/null
nft flush chain inet azure-mss forward
nft add rule inet azure-mss forward iifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360
nft add rule inet azure-mss forward oifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360
