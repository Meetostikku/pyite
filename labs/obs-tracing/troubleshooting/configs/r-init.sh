# r1, r2: FRR only; no management default route, so nothing leaves the lab
ip route del default dev eth0 2>/dev/null
true
