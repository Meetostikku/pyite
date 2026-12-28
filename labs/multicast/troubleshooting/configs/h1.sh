ip addr add 192.168.4.10/24 dev eth1
ip route replace default via 192.168.4.1
# a set-top box at HQ
sysctl -qw net.ipv4.conf.eth1.force_igmp_version=2
# the channels it is tuned to: group, and the source for a source-specific channel
cat > /etc/viewers <<'END'
239.1.1.1
239.1.1.9
239.2.2.2
232.1.1.1 192.168.1.10
END
cat > /usr/local/bin/viewers <<'END'
#!/bin/sh
# viewers restart: leave every channel, then tune to each line of /etc/viewers
pkill iperf 2>/dev/null; sleep 0.5
grep -v '^#' /etc/viewers | while read g s; do
  [ -n "$g" ] || continue
  if [ -n "$s" ]; then
    setsid nohup iperf -s -u -B $g -H $s >/dev/null 2>&1 </dev/null &
  else
    setsid nohup iperf -s -u -B $g >/dev/null 2>&1 </dev/null &
  fi
done
echo "tuned to: $(grep -v '^#' /etc/viewers | awk '{print $1}' | tr '\n' ' ')"
END
chmod +x /usr/local/bin/viewers
viewers restart >/dev/null
