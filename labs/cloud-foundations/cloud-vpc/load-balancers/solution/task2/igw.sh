# Task 2: a public address for the layer 4 load balancer
nft add element ip igw eip_in  '{ 198.51.100.100 : 10.20.1.100 }' 2>/dev/null || true
nft add element ip igw eip_out '{ 10.20.1.100 : 198.51.100.100 }' 2>/dev/null || true
