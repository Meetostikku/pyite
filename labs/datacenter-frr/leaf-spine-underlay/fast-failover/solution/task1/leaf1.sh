# Lower the timers for the spines peer group, then reset both sessions: BGP offers a hold time only
# in its OPEN message, so the new values count from the next session.
vtysh -c 'configure terminal' -c 'router bgp 65101' -c 'neighbor spines timers 3 9' -c 'end' -c 'clear bgp *'
sleep 8
