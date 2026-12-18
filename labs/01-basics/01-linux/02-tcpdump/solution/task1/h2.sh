mkdir -p /root/answers
ping -c1 -W1 192.168.2.1 >/dev/null
ip neigh show 192.168.2.1 | awk '{print $5}' > /root/answers/src-mac
