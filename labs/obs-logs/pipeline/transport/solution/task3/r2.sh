# Task 3: 1,000 numbered lines while the relay can't reach logs: first wait until Task 2's lines are all sent
for i in $(seq 120); do [ -f /tmp/seqsend-tcp.done ] && break; sleep 1; done
( sleep 20; seqsend outage-test 1000 ) >/dev/null 2>&1 &
