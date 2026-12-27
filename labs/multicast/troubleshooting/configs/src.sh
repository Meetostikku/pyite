ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# the streaming server: one line per channel (group, TTL, name), 16 kbit/s each
cat > /etc/channels <<'END'
# group     ttl  name
239.1.1.1   8    all-hands
239.1.1.9   3    lobby-camera
239.2.2.2   8    sales
232.1.1.1   8    news
END
cat > /usr/local/bin/channels <<'END'
#!/bin/sh
# channels restart: stop every stream and start one per line of /etc/channels
pkill -f "chan-loop" 2>/dev/null; pkill iperf 2>/dev/null; for i in $(seq 50); do pgrep -x iperf >/dev/null || break; sleep 0.2; done
grep -v '^#' /etc/channels | while read g ttl name; do
  [ -n "$g" ] || continue
  setsid nohup sh -c "while :; do iperf -c $g -u -T $ttl -b 16k -l 200 -t 600; sleep 1; done # chan-loop $name" >/dev/null 2>&1 </dev/null &
done
echo "streaming: $(grep -v '^#' /etc/channels | awk '{print $1}' | tr '\n' ' ')"
END
chmod +x /usr/local/bin/channels
channels restart >/dev/null
