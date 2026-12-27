#!/bin/sh
# Task 3: ping web1 through the new network ACL (it fails: the answers are refused on the way out)
sleep 8
ping -c 3 -W 1 198.51.100.10 || true
sleep 12
