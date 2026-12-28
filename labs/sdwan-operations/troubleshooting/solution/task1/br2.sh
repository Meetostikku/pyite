# br2's LTE port had 192.0.2.18/30 typed in, not the 192.0.2.10/30 on the operator's hand-off sheet. With
# no address in 192.0.2.8/30, br2 couldn't reach its LTE gateway 192.0.2.9, its route to the LTE network
# stayed unusable, and no tunnel over LTE ever came up.
vtysh -c 'configure terminal' -c 'interface eth5' -c 'no ip address 192.0.2.18/30' -c 'ip address 192.0.2.10/30' >/dev/null 2>&1
true
