#!/bin/sh
# tgw: the transit gateway, a regional router the cloud runs for you, with one attachment per VPC
ip route del default dev eth0 2>/dev/null || true
