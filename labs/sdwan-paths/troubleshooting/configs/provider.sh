# A provider router: `flaky`, a helper that makes one of its links lose packets on and off.
ip route del default dev eth0 2>/dev/null || true
cat > /usr/local/bin/flaky <<'SCRIPT'
#!/bin/sh
# flaky IFACE LOSS SECONDS   in the background: LOSS % packet loss on IFACE's egress for SECONDS, then none for
#                            SECONDS, again and again (tc netem, as you would type it)
# flaky stop                 stop, and take the loss off
if [ "$1" = stop ]; then
  [ -f /run/flaky.pid ] && kill "$(cat /run/flaky.pid)" 2>/dev/null
  rm -f /run/flaky.pid
  [ -f /run/flaky.if ] && tc qdisc del dev "$(cat /run/flaky.if)" root 2>/dev/null
  rm -f /run/flaky.if
  echo "flaky stopped"; exit 0
fi
[ $# -eq 3 ] || { sed -n '2,5p' "$0"; exit 2; }
"$0" stop >/dev/null
echo "$1" > /run/flaky.if
setsid sh -c "while :; do tc qdisc replace dev $1 root netem loss $2%; sleep $3; tc qdisc del dev $1 root; sleep $3; done" \
  </dev/null >/dev/null 2>&1 &
echo $! > /run/flaky.pid
echo "flaky: $2% loss on $1 for $3 s, then none for $3 s, until 'flaky stop'"
SCRIPT
chmod 755 /usr/local/bin/flaky
# lte: a mobile link is slower and less even than a wired one. This lab's choice: 30 ms of delay each way,
# give or take up to 10 ms per packet (tc-netem's delay TIME JITTER), so delay and jitter limits have something to judge
if [ "$(hostname)" = lte ]; then
  tc qdisc replace dev eth1 root netem delay 30ms 10ms
  tc qdisc replace dev eth2 root netem delay 30ms 10ms
fi
true
# the provider's bad morning: a minute after it starts, the private WAN loses 5% of what it sends, both ways
if [ "$(hostname)" = mpls ]; then
  (sleep 60; tc qdisc replace dev eth1 root netem loss 5%; tc qdisc replace dev eth2 root netem loss 5%) \
    </dev/null >/dev/null 2>&1 &
fi
true
