sysctl -w net.ipv4.tcp_rmem="4096 131072 2097152" >/dev/null
sysctl -w net.ipv4.tcp_window_scaling=1 >/dev/null
