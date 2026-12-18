# a trickle: one line every half second for 30 s, to the sink on server
pgrep -f 'TCP:192.168.2.10:9000' >/dev/null || \
  ( (while sleep 0.5; do echo hello; done) | setsid timeout 30 socat -u - TCP:192.168.2.10:9000 >/dev/null 2>&1 & )
sleep 2
