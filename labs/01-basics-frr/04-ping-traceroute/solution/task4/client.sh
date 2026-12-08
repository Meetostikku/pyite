mkdir -p /root/answers
for _ in 1 2 3 4 5; do
  a=$(ping -c1 -W5 192.168.2.99 | awk '/^From/ {print $2; exit}')
  [ -n "$a" ] && break
  sleep 2
done
echo "$a" > /root/answers/unreachable
