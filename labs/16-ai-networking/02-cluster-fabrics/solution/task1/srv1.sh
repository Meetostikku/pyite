#!/bin/sh
ip route replace default via 192.168.1.1 dev eth2 table 100
ip route replace default via 192.168.3.1 dev eth3 table 101
ip rule del from 192.168.1.10 table 100 2>/dev/null || true
ip rule add from 192.168.1.10 table 100
ip rule del from 192.168.3.10 table 101 2>/dev/null || true
ip rule add from 192.168.3.10 table 101
