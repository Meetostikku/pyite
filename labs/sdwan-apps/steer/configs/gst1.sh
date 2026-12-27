# gst1: a visitor's laptop on br1's guest segment. It uses the Internet's own DNS server (192.0.2.53), never the
# company's resolver, and its user opens a page every few seconds. Until apps-steer-breakout gives the
# segment its own way out, nothing it sends gets an answer.
ip addr add 10.1.2.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.1.2.1
echo "nameserver 192.0.2.53" > /etc/resolv.conf
cat > /usr/local/bin/guest-loop <<'SCRIPT'
#!/bin/sh
while :; do
  curl -sk -m 4 -o /dev/null https://news.example/
  sleep 5
done
SCRIPT
chmod 755 /usr/local/bin/guest-loop
pgrep -f guest-loop >/dev/null || (setsid nohup /usr/local/bin/guest-loop >/dev/null 2>&1 < /dev/null &)
true
