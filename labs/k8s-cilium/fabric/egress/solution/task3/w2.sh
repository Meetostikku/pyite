#!/usr/bin/env bash
# Task 3: the egress IP on the gateway's own device. Cilium uses an address that is already there; it adds none.
ip addr replace 192.168.2.50/24 dev eth1
