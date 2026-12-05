# send 2 MB to slowreader; retry until it listens (server's step may run after this one)
pgrep -f 'TCP:192.168.2.10:7000' >/dev/null || \
  (head -c 2000000 /dev/zero | setsid nohup socat -u - TCP:192.168.2.10:7000,retry=20,interval=1 >/dev/null 2>&1 &)
