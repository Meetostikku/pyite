# 5% loss toward hq; give the controller time to see it and move voice before Task 4 stops it
tc qdisc replace dev eth1 root netem loss 5%
sleep 25
