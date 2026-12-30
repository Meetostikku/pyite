# sr0: the dummy interface FRR's IS-IS installs SRv6 SIDs on (FRR docs: created by hand, named sr0 by default)
ip link add sr0 type dummy 2>/dev/null; ip link set sr0 up
