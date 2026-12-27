# Task 4: a 2-second flap of r1–r2, then wait for the page from the textfile counter
t=$(python3 -c 'import time; print(time.time())')
pull eth2; sleep 2; restore eth2
wait-page BGPSessionReset 10.0.12.1 "$t" | tee -a /var/log/pyite-measure.log
