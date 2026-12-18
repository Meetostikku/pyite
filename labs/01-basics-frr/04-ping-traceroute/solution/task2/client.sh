mkdir -p /root/answers
traceroute -n -q1 -w1 -m2 192.168.2.10 2>/dev/null | awk '$1 == 2 {print $2}' > /root/answers/hop2
