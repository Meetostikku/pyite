mkdir -p /root/answers
grep /udp /etc/services | wc -l > /root/answers/udp-count
