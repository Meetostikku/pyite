#!/usr/bin/env bash
set -euo pipefail
ip route replace 10.99.0.0/24 via 192.168.50.10 dev eth1
