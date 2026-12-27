mkdir -p /root/answers
for _ in 1 2 3 4 5 6 7 8 9 10; do
  ping -c1 -W2 192.168.10.1 >/dev/null 2>&1 && break
  sleep 2
done
ip neigh show 192.168.10.1 | awk '{print $5}' > /root/answers/r1-mac
