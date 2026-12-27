# Task 3: the exporter on eth3 ran with a packet filter that kept only packets from 192.168.0.0/16, the
# customers' side: replies from the Internet never reached its cache. Start it again without the filter.
p=$(cat /run/softflowd-eth3.pid 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null; while [ -n "$p" ] && kill -0 "$p" 2>/dev/null; do sleep 0.2; done
softflowd -i eth3 -n 192.168.50.10:4739 -v 10 -t maxlife=60 -t tcp.fin=1 -t udp=30 -t expint=5 \
  -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
# send the first records after 20 s of pings, rather than at the 60-second active timeout
setsid sh -c 'sleep 20; softflowctl -c /run/softflowd-eth3.ctl expire-all' >/dev/null 2>&1 < /dev/null &
