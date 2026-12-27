# the last lab's loss on the Internet ends; give the probes' window time to forget it
tc qdisc del dev eth1 root 2>/dev/null
sleep 15
