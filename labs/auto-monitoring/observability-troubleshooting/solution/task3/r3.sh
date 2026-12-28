# Ticket 3, the test: take r3's BGP session to r1 down long enough to page (for: 20s), then bring it back
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'neighbor 10.255.0.1 shutdown'
sleep 50
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'no neighbor 10.255.0.1 shutdown'
sleep 15
