tc qdisc replace dev eth2 root netem delay 20ms rate 10mbit limit 200 loss 2%
