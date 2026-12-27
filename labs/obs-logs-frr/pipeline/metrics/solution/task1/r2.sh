# Task 1: restart r2's session to r1, so there are session changes in the last 5 minutes to count
vtysh -c 'clear bgp 10.0.12.0'
sleep 10
