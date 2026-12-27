# Task 3: r4's FRR logs to syslog at informational, facility local7. The solution runs r4 before relay, so it
# waits for the relay's filter first; then it logs one line from another program (which the relay keeps but
# doesn't forward) and resets its session to r3, so bgpd has something to say.
( sleep 10
  vtysh -c 'configure terminal' -c 'log syslog informational' -c 'log facility local7'
  sleep 2; logger -t pyite-test -p local7.notice 'filter test'
  vtysh -c 'clear bgp 10.0.34.0' ) >/dev/null 2>&1 &
