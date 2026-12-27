#!/bin/sh
# Task 1: announce the data center's DNS subnet to the cloud, so the transit gateway learns a route to dcdns
vtysh -c 'configure terminal' -c 'router bgp 65010' -c 'address-family ipv4 unicast' -c 'network 192.168.20.0/24' \
  -c 'exit-address-family'
