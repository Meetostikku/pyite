# Task 3: the same pull with the shorter path, timed again
t=$(python3 -c 'import time; print(time.time())')
pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t" | tee -a /var/log/pyite-measure.log
restore eth2
sleep 10
