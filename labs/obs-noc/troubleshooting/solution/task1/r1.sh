# Ticket 1: after the route-map change (r1.conf, applied after this), read the updates again
( sleep 3; vtysh -c 'clear bgp * soft in' ) >/dev/null 2>&1 &
