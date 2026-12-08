# Task 2: two transit gateway route tables as Linux VRFs. An attachment's interface sits in the VRF
# of the route table it is associated with: VPC A and B (eth1, eth2) in rt-spokes, VPC C (eth3) in rt-shared.
ip link show rt-spokes >/dev/null 2>&1 || ip link add rt-spokes type vrf table 10
ip link show rt-shared >/dev/null 2>&1 || ip link add rt-shared type vrf table 20
ip link set rt-spokes up
ip link set rt-shared up
ip link set eth1 master rt-spokes
ip link set eth2 master rt-spokes
ip link set eth3 master rt-shared
