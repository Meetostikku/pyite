# Task 4: both softflowd processes again, with a 10-second active timeout
for i in 4 5; do
  [ -f /run/softflowd-eth$i.pid ] && kill "$(cat /run/softflowd-eth$i.pid)" 2>/dev/null; sleep 1
  softflowd -i $i:eth$i -n 192.168.101.10:4739 -v 10 -t maxlife=10 -t tcp.fin=1 -t udp=10 -t expint=5 \
    -p /run/softflowd-eth$i.pid -c /run/softflowd-eth$i.ctl
done
