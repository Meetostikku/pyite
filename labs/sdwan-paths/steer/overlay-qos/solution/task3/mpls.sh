# the private WAN's line to hq goes dark: voice joins bulk on the Internet
ip link set eth1 down
sleep 25   # a window of lost probes on both edges, then the moves (sdwan-ctl log)
