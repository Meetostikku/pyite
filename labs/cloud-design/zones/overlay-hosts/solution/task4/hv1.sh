# Task 4: hv1 answers ARP for the VMs it knows from EVPN itself, so the request never crosses the fabric
bridge link set dev vx10341 neigh_suppress on
