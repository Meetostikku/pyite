# Task 1: 1,000 numbered lines through the lossy link. The solution runs r2 before relay, so the lines start
# after a pause, once the relay has switched to UDP (20 s: a slow machine's rsyslog restart can take several).
# The next task waits for /tmp/seqsend-udp.done before it changes anything.
rm -f /tmp/seqsend-udp.done
( sleep 20; seqsend udp-test 1000; sleep 3; touch /tmp/seqsend-udp.done ) >/dev/null 2>&1 &
