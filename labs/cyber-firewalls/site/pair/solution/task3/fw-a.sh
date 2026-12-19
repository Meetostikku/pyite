# Task 3: fail fw-a while the HA test runs, then bring it back
sleep 6
pkill -x keepalived
sleep 12
keepalived -D
sleep 16      # the test runs 30 s in all
