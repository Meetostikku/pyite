# Task 2: allocate the elastic IP 198.51.100.30 and associate it with the load balancer's address
nft add element ip igw eip_in  '{ 198.51.100.30 : 10.20.1.30 }' 2>/dev/null || true
nft add element ip igw eip_out '{ 10.20.1.30 : 198.51.100.30 }' 2>/dev/null || true
