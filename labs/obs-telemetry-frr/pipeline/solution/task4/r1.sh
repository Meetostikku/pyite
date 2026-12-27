# Task 4: r1 writes its BGP neighbors' connection counters for the textfile collector, every 15 s
pgrep -f bgp-textfile >/dev/null || (nohup bgp-textfile 15 >/dev/null 2>&1 &)
sleep 1
