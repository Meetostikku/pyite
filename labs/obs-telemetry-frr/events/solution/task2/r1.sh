# Task 2: pull r1–r2 on r1's side, wait for the page and say how long it took, then put the link back
t=$(python3 -c 'import time; print(time.time())')
pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t" | tee -a /var/log/pyite-measure.log
restore eth2
sleep 10
