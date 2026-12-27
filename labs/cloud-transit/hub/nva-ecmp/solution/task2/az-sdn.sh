# Task 2: Enable IP forwarding on az-nva2's network interface (its port on the fabric is eth5)
nft add element inet azsdn ip_forwarding '{ "eth5" }'
