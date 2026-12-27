# Task 1: peer vnet-spoke2 with vnet-hub. Each side's route table gets the other's subnets, next hop
# "Virtual network peering": hub subnets in vnet-spoke2's table (32), spoke2's subnet in vnet-hub's (30).
ip route replace 10.30.1.0/24 dev eth3 table 32
ip route replace 10.30.2.0/24 dev eth4 table 32
ip route replace 10.32.1.0/24 dev eth2 table 30
