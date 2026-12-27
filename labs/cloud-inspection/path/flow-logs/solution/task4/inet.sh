#!/bin/sh
# Task 4: ping web1 again: the answers leave web-a now
sleep 8
ping -c 3 -W 1 198.51.100.10 || true
sleep 12
