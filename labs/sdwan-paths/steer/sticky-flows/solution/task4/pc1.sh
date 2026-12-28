# wait (about a minute at most) until the controller has moved bulk off the lossy Internet: a one-second
# test to srv's second port then takes the private WAN, without the Internet's 30 ms of delay (iperf3 -J
# reports the connection's mean round-trip time, in microseconds); then the new transfer
i=0
while [ $i -lt 25 ]; do
  rtt=$(iperf3 -c 10.0.0.10 -p 5202 -t 1 -J 2>/dev/null | grep -o '"mean_rtt":[[:space:]]*[0-9]*' | grep -o '[0-9]*$' | head -1)
  [ -n "$rtt" ] && [ "$rtt" -lt 15000 ] && break
  i=$((i + 1))
  sleep 1
done
setsid sh -c 'iperf3 -c 10.0.0.10 -p 5202 -t 30 -b 2M > /tmp/new.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 4
