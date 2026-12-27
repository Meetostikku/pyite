# Task 4: take r3's session to srl1 down for a few seconds, then back, so both ends log it.
vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'neighbor 10.0.34.1 shutdown'
sleep 5
vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'no neighbor 10.0.34.1 shutdown'
sleep 15
