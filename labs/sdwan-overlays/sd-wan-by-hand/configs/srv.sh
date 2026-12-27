ip addr add 10.9.0.10/24 dev eth1
ip route replace default via 10.9.0.1
ip -6 route del default dev eth0 2>/dev/null
# the head office's two "applications": a voice-like UDP echo on port 5004, and the host image's
# iperf3 server on TCP port 5201 (already running) standing in for backups and other bulk transfers
pgrep -f "UDP4-LISTEN:[5]004" >/dev/null || (setsid nohup socat UDP4-LISTEN:5004,fork,reuseaddr EXEC:cat >/dev/null 2>&1 < /dev/null &)
