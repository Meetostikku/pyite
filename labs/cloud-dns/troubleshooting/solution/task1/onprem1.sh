#!/bin/sh
# Ticket 1: a static route for 10.20.2.0/23 sent everything for the resolver endpoints' subnets (res-a and res-b,
# where in-app and out-app have their addresses) to the Internet; it was more specific than the BGP route to
# 10.20.0.0/16 over the VPN, so dcdns's answers to out-app and its queries to in-app never reached the cloud.
vtysh -c 'configure terminal' -c 'no ip route 10.20.2.0/23 198.51.100.0'
