# a light fault, left on: path B drops 6 % of what r2 sends towards r3; then 100 s for the heavy fault
# of Task 2 to leave the 3-minute window
tc qdisc replace dev eth1 root netem loss 6%
sleep 100
true
