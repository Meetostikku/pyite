# Task 2: Enable IP forwarding on the NVA's network interface (its port on the fabric is eth3): the fabric stops
# checking its source and destination addresses
nft add element inet azsdn ip_forwarding '{ "eth3" }'
