tc qdisc replace dev eth1 root tbf rate 10mbit burst 16kb limit 32kb
sysctl -w net.ipv4.tcp_limit_output_bytes=131072
