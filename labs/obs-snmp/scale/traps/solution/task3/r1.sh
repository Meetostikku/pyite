# Task 3: one flap of eth3, so the new handler gets a notification
sleep 2
ip link set eth3 down; sleep 12; ip link set eth3 up; sleep 6
