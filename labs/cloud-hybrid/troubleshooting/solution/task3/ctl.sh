#!/bin/sh
# Ticket 3: routes.tf, left from the circuit outage, holds a static transit gateway route for 192.168.10.0/24 to
# the VPN's attachment. A static route outranks every propagated route for the same range, the Direct Connect
# gateway's included, so the hub sent to the data center by the VPN even with both circuits up. Take it out of the
# code and apply: the circuits' routes, propagated by the Direct Connect gateway, are used again.
cd /root/cloud
rm -f routes.tf
tofu apply -auto-approve -input=false -no-color
