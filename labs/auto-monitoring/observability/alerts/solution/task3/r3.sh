# Task 3: repair it: r3 re-enables its BGP session to r1
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'no neighbor 10.255.0.1 shutdown'
sleep 15
