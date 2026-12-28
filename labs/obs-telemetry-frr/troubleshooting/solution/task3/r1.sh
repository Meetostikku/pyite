# Ticket 3: r1's textfile put a changing value in a label, so every write made new series; take it out
sed -i 's/,up_ms=\\"\\(.value.bgpTimerUpMsec)\\"//' /usr/local/bin/bgp-textfile
grep -q up_ms /usr/local/bin/bgp-textfile && echo "up_ms still there"
pkill -f bgp-textfile; for i in $(seq 50); do pgrep -x bgp-textfile >/dev/null || break; sleep 0.2; done
(nohup bgp-textfile 15 >/dev/null 2>&1 &)
sleep 65
