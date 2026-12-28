# pull path B's cable at r2 for 45 seconds, as the topology's link pull does
ip link set eth1 down
sleep 45
ip link set eth1 up
true
