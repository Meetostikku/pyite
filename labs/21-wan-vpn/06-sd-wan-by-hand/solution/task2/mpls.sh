# the private WAN has a bad day: 150 ms extra delay on the way to the head office
tc qdisc replace dev eth2 root netem delay 150ms
