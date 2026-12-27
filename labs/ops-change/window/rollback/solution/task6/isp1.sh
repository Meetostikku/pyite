# Task 6, isp1's side: isp1's NOC answers OPS-313 and clears the session to Copperleaf's edge1. Only the provider
# can: the session is down at isp1's end (maximum-prefix), and a clear on edge1 would not bring it up.
echo "solution: chg-window-rollback task6 (isp1): isp1's NOC clears the session to edge1"
vtysh -c 'clear bgp 100.64.1.1'
true
