# br1's broadband line loses 10% of what br1 sends
tc qdisc replace dev eth3 root netem loss 10%
# give the controller time to move voice to LTE
sleep 25
