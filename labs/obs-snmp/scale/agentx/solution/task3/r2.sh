# Task 3: drop the BGP session to r1 and bring it back
vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'neighbor 10.0.1.0 shutdown' -c 'end' >/dev/null
sleep 5
vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'no neighbor 10.0.1.0 shutdown' -c 'end' >/dev/null
sleep 10
