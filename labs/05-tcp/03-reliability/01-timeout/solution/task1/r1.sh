# black out the WAN for 6 seconds, then bring it back
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200 loss 100%
sleep 6
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 200
