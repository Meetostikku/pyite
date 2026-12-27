#!/bin/sh
# Task 2 (sw1): the MAC table and the WIDS point at eth2 (the rogue's wall port). Shut it.
ip link set eth2 down
echo "port eth2 shut; the rogue is cut off from the LAN"
