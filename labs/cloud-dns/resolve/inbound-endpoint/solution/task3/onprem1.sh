#!/bin/sh
# Task 3: the route back to Google Cloud's forwarding source range, over both tunnels, as with a static VPN
vtysh -c 'configure terminal' -c 'ip route 35.199.192.0/19 169.254.10.1' -c 'ip route 35.199.192.0/19 169.254.10.5' -c 'end'
