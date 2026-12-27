# A second exporter on the broadband port, eth3: what leaves the branch there, after NAT, and the tunnel wgi
pgrep -f 'softflowd -i eth3' >/dev/null || softflowd -i eth3 -n 10.1.9.2:4740 -v 10 \
  -t maxlife=60 -t tcp.fin=1 -t expint=5 -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
setsid sh -c 'sleep 10; softflowctl -c /run/softflowd-eth3.ctl send-template' >/dev/null 2>&1 < /dev/null &
true
