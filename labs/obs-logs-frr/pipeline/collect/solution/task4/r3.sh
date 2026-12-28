# Task 4: take r3's session to r4 down for a few seconds, then back, so both ends log it. First wait out
# Task 3's solution, which turns on r4's syslog output in the background about 10 s after it starts.
sleep 25
vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'neighbor 10.0.34.1 shutdown'
sleep 5
vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'no neighbor 10.0.34.1 shutdown'
sleep 15
