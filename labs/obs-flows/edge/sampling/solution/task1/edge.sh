# Task 1: a second softflowd on eth4, the link to isp2, sampling 1 packet in 10
pgrep -f 'softflowd -i eth4' >/dev/null || softflowd -i eth4 -n 192.168.50.10:4739 -v 10 -s 10 \
  -t maxlife=60 -t udp=10 -t expint=5 -p /run/softflowd-eth4.pid -c /run/softflowd-eth4.ctl
