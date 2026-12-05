ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# two channels, always on, 16 kbit/s each (10 small packets a second)
for g in 239.1.1.1 239.1.1.5; do
  setsid nohup sh -c "while :; do iperf -c $g -u -T 8 -b 16k -l 200 -t 600; sleep 1; done" >/dev/null 2>&1 </dev/null &
done
