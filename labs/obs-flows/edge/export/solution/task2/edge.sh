# Task 2: softflowd on eth3, the link to isp1: IPFIX to the collector, records of busy flows every 60 s and of
# finished TCP connections a second after their last FIN (checked every 5 s)
pgrep -f 'softflowd -i eth3' >/dev/null || softflowd -i eth3 -n 192.168.50.10:4739 -v 10 \
  -t maxlife=60 -t tcp.fin=1 -t expint=5 -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
