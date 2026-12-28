# the same test again, with the edge shaping
# iperf3 sets the test up over TCP, which voice's class (UDP 4000-4999) doesn't mark: it follows br1's routing
# table. Wait until unmarked TCP to srv gets an answer every time (port 9 is closed: a refusal is an answer,
# a timeout is a dead path), eight connections in a row, each from its own source port. BGP keeps the dead
# private WAN as a next hop until its hold time (180 s here) runs out.
ok=0
for i in $(seq 240); do
  timeout 2 bash -c '</dev/tcp/10.0.0.10/9' 2>/dev/null
  case $? in 0|1) ok=$((ok+1)) ;; *) ok=0 ;; esac      # 1: refused, an answer; timeout's kill (124 or 143): none
  [ $ok -ge 8 ] && break
  sleep 1
done
setsid sh -c 'iperf3 -c 10.0.0.10 -p 5201 -b 10M -t 25 > /tmp/bulk-edge.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 5
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 10 </dev/null > /tmp/voice-edge.log 2>&1
sleep 12
true
