# push 2 MB to slowreader on server port 7000; retry until server's step below has started it
setsid nohup sh -c 'for i in $(seq 90); do head -c 2000000 /dev/zero | socat -u - TCP:192.168.2.10:7000 && exit 0; sleep 1; done' >/dev/null 2>&1 </dev/null &
