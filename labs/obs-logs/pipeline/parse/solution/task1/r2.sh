# Task 1: take r2's session to r1 down for a few seconds, then back, so there is a fresh Down to find
vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'neighbor 10.0.12.0 shutdown'
sleep 5
vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'no neighbor 10.0.12.0 shutdown'
sleep 15
