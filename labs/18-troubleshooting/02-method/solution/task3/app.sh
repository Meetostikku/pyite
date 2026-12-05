#!/bin/sh
ip route del 192.168.4.0/24 via 192.168.2.254 2>/dev/null || true
