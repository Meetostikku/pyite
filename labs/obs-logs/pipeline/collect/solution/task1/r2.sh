# Task 1: restart r2's BGP sessions, so r2 (and r3) log something new for the relay to forward. The solution runs r2 before relay, so it waits for the forward rule first.
( sleep 6; vtysh -c "clear bgp *" ) >/dev/null 2>&1 &

