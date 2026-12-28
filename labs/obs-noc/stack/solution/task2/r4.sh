# Task 2: the known event, r4's link to r3 down for 15 s
python3 -c 'import time; print("down", time.time())' > /var/lib/measure-cause
ip link set eth2 down; sleep 15; ip link set eth2 up
python3 -c 'import time; print("up", time.time())' >> /var/lib/measure-cause
