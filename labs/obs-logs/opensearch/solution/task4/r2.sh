# Task 4: a few more session changes, for the searches
( for i in 1 2 3; do sleep 10; vtysh -c 'clear bgp 10.0.12.0' >/dev/null; done ) &
