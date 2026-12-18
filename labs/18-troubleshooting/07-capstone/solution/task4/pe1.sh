#!/bin/sh
nft delete table ip filter 2>/dev/null || true
ip link set gre1 mtu 1396
