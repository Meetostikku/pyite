#!/bin/sh
ip link set gre1 mtu 1376
nft delete table inet mssclamp 2>/dev/null || true
nft add table inet mssclamp
nft add chain inet mssclamp forward '{ type filter hook forward priority mangle; policy accept; }'
nft add rule inet mssclamp forward oifname "gre1" tcp flags syn tcp option maxseg size set 1336
nft add rule inet mssclamp forward iifname "gre1" tcp flags syn tcp option maxseg size set 1336
