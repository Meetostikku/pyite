#!/bin/sh
# Ticket 3: laptop2's DHCP requests leave ap1 tagged VLAN 20 and reach sw1 on eth1, but sw1's uplink to
# r1 (eth2) doesn't carry VLAN 20, so they never reach r1. Add VLAN 20, tagged, to the uplink.
bridge vlan add dev eth2 vid 20
