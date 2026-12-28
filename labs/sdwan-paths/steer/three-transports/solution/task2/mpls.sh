# the private WAN's line to br1 is cut
ip link set eth2 down
# give the controller time to see the cut and move voice
sleep 20
