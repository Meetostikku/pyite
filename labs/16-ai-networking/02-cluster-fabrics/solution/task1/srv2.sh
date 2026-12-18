#!/bin/sh
ip route replace default via 192.168.2.1 dev eth2 table 100
ip route replace default via 192.168.4.1 dev eth3 table 101
ip rule del from 192.168.2.10 table 100 2>/dev/null || true
ip rule add from 192.168.2.10 table 100
ip rule del from 192.168.4.10 table 101 2>/dev/null || true
ip rule add from 192.168.4.10 table 101
