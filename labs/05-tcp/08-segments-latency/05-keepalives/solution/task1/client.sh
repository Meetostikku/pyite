# a quiet connection that checks the other end is still there after 20 s of silence
pgrep -f 'keepidle=20' >/dev/null || \
  setsid nohup socat TCP:192.168.2.10:7100,keepalive,keepidle=20,keepintvl=5,keepcnt=3 EXEC:'sleep 3600' >/dev/null 2>&1 </dev/null &
sleep 1
