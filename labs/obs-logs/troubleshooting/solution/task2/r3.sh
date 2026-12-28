# Task 2: restart the session to srl1 once srl1's filter is fixed (srl1 is applied after r3 in this task)
( sleep 20; vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'neighbor 10.0.34.1 shutdown'; sleep 5
  vtysh -c 'configure terminal' -c 'router bgp 65003' -c 'no neighbor 10.0.34.1 shutdown' ) >/dev/null 2>&1 &
