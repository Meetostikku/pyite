# Ticket 2: the tester's pull of r2–r3 again, on r3's side, until the page comes, then put it back
t=$(python3 -c 'import time; print(time.time())')
pull eth2
wait-page BGPPeerDown 10.0.23.0 "$t" | tee -a /var/log/pyite-measure.log
restore eth2
sleep 5
