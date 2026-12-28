# Task 2: the same 1,000 lines, now over TCP: first wait until Task 1's lines are all sent, so the relay
# (next in this task) switches to TCP only then
for i in $(seq 120); do [ -f /tmp/seqsend-udp.done ] && break; sleep 1; done
rm -f /tmp/seqsend-tcp.done
( sleep 20; seqsend tcp-test 1000; sleep 3; touch /tmp/seqsend-tcp.done ) >/dev/null 2>&1 &
