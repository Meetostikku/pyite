# Task 1: a stricter home router: forget a quiet UDP flow after 20 seconds, replied or not
sysctl -w net.netfilter.nf_conntrack_udp_timeout=20 net.netfilter.nf_conntrack_udp_timeout_stream=20
