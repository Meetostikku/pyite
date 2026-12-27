# edge: FRR, and the two flow exporters the flow-edge series left running: softflowd on eth3 (the link to isp1)
# and on eth4 (the link to isp2, sampled 1 packet in 100 since the link's upgrade), both sending IPFIX to the
# collector. No management default route, so nothing leaves the lab.
ip route del default dev eth0 2>/dev/null
# softflowd connects its export socket when it starts, and exits if the collector can't be reached yet
# ("connect() error: Network unreachable"): the route to the collector comes from core over BGP, after boot.
# So the exporters start in the background once edge has that route; each starts once (its pid file says
# whether it runs) and writes what it says on start to /var/log/softflowd-<interface>.log (#1671).
setsid sh -c '
exporter() {
  i=$1; shift
  [ -f /run/softflowd-$i.pid ] && kill -0 "$(cat /run/softflowd-$i.pid)" 2>/dev/null && return 0
  # the options before "$@": a filter comes last on the command line, after every option
  softflowd -i "$i" -n 192.168.50.10:4739 -v 10 -p /run/softflowd-$i.pid -c /run/softflowd-$i.ctl "$@" \
    >> /var/log/softflowd-$i.log 2>&1
}
n=0; until ip route get 192.168.50.10 2>/dev/null | grep -qv "dev eth0" || [ $n -ge 300 ]; do sleep 1; n=$((n + 1)); done
exporter eth3 -t maxlife=60 -t tcp.fin=1 -t udp=30 -t expint=5 src net 192.168.0.0/16
exporter eth4 -s 100 -t maxlife=60 -t tcp.fin=1 -t udp=10 -t expint=5
# the first records (with the templates) go out within half a minute
sleep 25; for c in /run/softflowd-eth3.ctl /run/softflowd-eth4.ctl; do softflowctl -c "$c" expire-all; done
' >/dev/null 2>&1 < /dev/null &
true
