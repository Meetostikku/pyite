# FRR applies a new OSPF distance only to routes it installs after the change, so recalculate them
vtysh -c 'configure terminal' -c 'router ospf' -c 'distance ospf external 200' -c 'end' -c 'clear ip ospf process'
