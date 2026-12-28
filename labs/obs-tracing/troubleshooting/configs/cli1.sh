# cli1: a customer, 192.168.1.10 on r1's LAN. `orders N` sends N orders to the front, one after another.
ip addr add 192.168.1.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.0.0.0/8 via 192.168.1.1
cat > /usr/local/bin/orders <<'SH'
#!/bin/sh
# orders [N]: send N orders (default 20) to http://front:8080/order, one after another, then print how many got
# each answer and the times: the fastest, the median, the 95th percentile and the slowest, in milliseconds.
# orders --background: keep sending, about 5 orders a second, until `orders --stop`.
case "${1:-}" in
  --background)
    if [ -f /run/orders.pid ] && kill -0 "$(cat /run/orders.pid)" 2>/dev/null; then echo "already sending"; exit 0; fi
    nohup sh -c 'while :; do curl -s -o /dev/null -m 10 http://front:8080/order; sleep 0.2; done' >/dev/null 2>&1 &
    echo $! > /run/orders.pid; echo "sending orders in the background (process $!)"; exit 0 ;;
  --stop)
    [ -f /run/orders.pid ] && kill "$(cat /run/orders.pid)" 2>/dev/null; rm -f /run/orders.pid; echo "stopped"; exit 0 ;;
esac
n=${1:-20}
out=$(mktemp)
i=0
while [ $i -lt "$n" ]; do
  curl -s -o /dev/null -m 10 -w '%{http_code} %{time_total}\n' http://front:8080/order >> "$out"
  i=$((i + 1))
done
awk '{print $1}' "$out" | sort | uniq -c | awk '{printf "%s answers: %s\n", $2, $1}'
awk '{printf "%.1f\n", $2 * 1000}' "$out" | sort -n |
  awk '{a[NR] = $1} END {p = int(NR * 0.95 + 0.5); if (p < 1) p = 1; printf "ms: min %s  median %s  p95 %s  max %s\n", a[1], a[int((NR + 1) / 2)], a[p], a[NR]}'
rm -f "$out"
SH
chmod 755 /usr/local/bin/orders
orders --background >/dev/null   # the shop's customers: about five orders a second from the start
true
