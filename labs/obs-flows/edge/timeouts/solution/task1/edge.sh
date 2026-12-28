# Task 1: restart softflowd on eth3 with a 15-second active timeout and a 30-second UDP idle timeout
[ -f /run/softflowd-eth3.pid ] && kill "$(cat /run/softflowd-eth3.pid)" 2>/dev/null; sleep 1
softflowd -i eth3 -n 192.168.50.10:4739 -v 10 -t maxlife=15 -t tcp.fin=1 -t udp=30 -t expint=5 \
  -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
