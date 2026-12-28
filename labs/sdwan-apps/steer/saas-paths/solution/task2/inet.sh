# br1's broadband gets slow: 40 ms added to everything the provider sends towards br1
tc qdisc replace dev eth2 root netem delay 40ms
true
