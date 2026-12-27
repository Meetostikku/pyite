# Task 2: 10.255.0.99/32 is in no change record and not in NetBox: take it off r3, the network follows NetBox
ip addr del 10.255.0.99/32 dev lo 2>/dev/null
true
