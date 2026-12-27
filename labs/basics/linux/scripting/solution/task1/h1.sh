mkdir -p /root/answers
for ip in 192.168.1.1 192.168.2.1 192.168.2.10 192.168.2.99; do
  if ping -c1 -W1 "$ip" >/dev/null; then echo "$ip up"; else echo "$ip down"; fi
done > /root/answers/sweep.txt
