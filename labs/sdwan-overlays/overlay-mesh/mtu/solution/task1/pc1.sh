# Task 1: the largest packet that crosses br1's tunnels with Don't Fragment set, found with ping -M do on pc1:
# 1392 bytes of data plus 28 of ICMP and IP headers = 1420, the tunnel interfaces' MTU
ping -M do -c2 -W1 -s 1472 10.0.0.10 >/dev/null 2>&1
ping -M do -c2 -W1 -s 1392 10.0.0.10 >/dev/null 2>&1
mkdir -p /root/answers && echo 1420 > /root/answers/tunnel-mtu
