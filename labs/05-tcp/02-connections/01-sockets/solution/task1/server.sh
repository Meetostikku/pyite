# a tiny chat service on TCP 7000: it echoes back whatever it receives
pgrep -f 'TCP4-LISTEN:7000' >/dev/null || \
  setsid nohup socat TCP4-LISTEN:7000,reuseaddr,fork EXEC:cat >/dev/null 2>&1 </dev/null &
