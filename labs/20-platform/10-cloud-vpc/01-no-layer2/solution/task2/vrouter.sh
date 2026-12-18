# Task 2 (the "API call"): assign 10.20.2.50 to app2's network interface as a secondary private address.
# The cloud does two things: it routes the address to that interface, and lets the VM send from it.
ip route replace 10.20.2.50/32 dev eth5
nft add element inet vpc eni_addrs '{ "eth5" . 10.20.2.50 }'
