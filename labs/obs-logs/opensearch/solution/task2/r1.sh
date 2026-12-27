# Task 2: give rsyslog something to send once its output is in (r1 runs before shipper; wait for it)
( sleep 15; vtysh -c 'clear bgp 10.0.12.1' >/dev/null ) &
