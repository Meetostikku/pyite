# The exporter on the staff LAN port: IPFIX to ids, a record of a busy flow every 60 s and of a finished TCP
# connection a second after its FINs (the cache is checked every 5 s). The templates go again after 10 s, in
# case the collector started after the first ones.
pgrep -f 'softflowd -i eth1' >/dev/null || softflowd -i eth1 -n 10.1.9.2:4739 -v 10 \
  -t maxlife=60 -t tcp.fin=1 -t expint=5 -p /run/softflowd-eth1.pid -c /run/softflowd-eth1.ctl
setsid sh -c 'sleep 10; softflowctl -c /run/softflowd-eth1.ctl send-template' >/dev/null 2>&1 < /dev/null &
true
