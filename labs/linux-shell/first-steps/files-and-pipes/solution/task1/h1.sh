mkdir -p /root/answers
grep -w ospf /etc/protocols | awk '{print $2}' > /root/answers/ospf-proto
