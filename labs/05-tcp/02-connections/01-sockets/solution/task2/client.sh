# open one connection to the chat service and keep it open for an hour
pgrep -f 'TCP:192.168.2.10:7000' >/dev/null || \
  setsid nohup socat TCP:192.168.2.10:7000 EXEC:'sleep 3600' >/dev/null 2>&1 </dev/null &
sleep 1
