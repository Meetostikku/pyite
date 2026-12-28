# Task 2: take r2's session to r1 down and up three times
for i in 1 2 3; do
  vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'neighbor 10.0.12.0 shutdown'
  sleep 4
  vtysh -c 'configure terminal' -c 'router bgp 65002' -c 'no neighbor 10.0.12.0 shutdown'
  sleep 12
done
