# shape the WAN to 2 Mbit/s, one FIFO of 100 packets under the shaper (rebuilt from scratch, so safe to run twice)
tc qdisc del dev eth2 root 2>/dev/null || true
tc qdisc add dev eth2 root handle 1: htb default 10
tc class add dev eth2 parent 1: classid 1:10 htb rate 2mbit ceil 2mbit
tc qdisc add dev eth2 parent 1:10 handle 10: pfifo limit 100
