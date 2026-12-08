vtysh -c "configure terminal" -c "ip prefix-list STAY-SHARED seq 5 permit 239.2.2.2/32" \
  -c "router pim" -c "spt-switchover infinity-and-beyond prefix-list STAY-SHARED"
# the policy applies to new state only: clear the old trees and ask h1 again
vtysh -c "clear ip mroute" -c "clear ip igmp interfaces"
