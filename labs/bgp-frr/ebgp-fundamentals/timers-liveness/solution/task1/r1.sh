# Lower r1's timers for the peer group, then reset the session: BGP offers a hold time only in its
# OPEN message, so the new value counts from the next session.
vtysh -c 'configure terminal' -c 'router bgp 65001' -c 'neighbor ebgp timers 3 9' -c 'end' -c 'clear bgp 10.0.12.1'
sleep 8
