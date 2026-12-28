#!/bin/sh
# Ticket 2: the MD5 key on the session to location 2 is dx-lab-kye-102; vif-dc-2.txt on ctl gives dx-lab-key-102.
# Set the VIF's key and start the session again.
vtysh -c 'configure terminal' -c 'router bgp 65010' -c 'neighbor 169.254.102.1 password dx-lab-key-102' -c 'end'
vtysh -c 'clear ip bgp 169.254.102.1' >/dev/null
