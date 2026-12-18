# Task 2: break the lab: r3 administratively shuts its BGP session to r1, then we wait for the page
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'neighbor 10.255.0.1 shutdown'
sleep 50
