ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# one TCP segment per packet in captures (tcp-segments-latency explains offloads)
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# cwnd-log [seconds]: five times a second, print the congestion window of this host's busiest
# connection to server (cwnd and ssthresh in segments, rtt in ms)
cat > /usr/local/bin/cwnd-log <<'PY'
#!/usr/bin/env python3
import re, subprocess, sys, time
dur = float(sys.argv[1]) if len(sys.argv) > 1 else 10
t0 = time.time()
print(" time  cwnd  ssthresh  rtt_ms")
while time.time() - t0 < dur:
    out = subprocess.run(["ss", "-tniH", "dst", "192.168.2.10"], capture_output=True, text=True).stdout
    best = None
    for line in out.splitlines():
        m = re.search(r"bytes_acked:(\d+)", line)
        if m and (best is None or int(m.group(1)) > best[0]):
            best = (int(m.group(1)), line)
    if best:
        get = lambda k: (re.search(r"(?<![a-z_])" + k + r":([\d.]+)", best[1]) or [None, "-"])[1]
        print(f"{time.time() - t0:5.1f} {get('cwnd'):>5} {get('ssthresh'):>9} {get('rtt'):>7}", flush=True)
    time.sleep(0.2)
PY
chmod +x /usr/local/bin/cwnd-log
