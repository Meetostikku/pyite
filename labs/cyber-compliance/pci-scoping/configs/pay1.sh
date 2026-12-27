# pay1: the shop's payment server. The tills send it card payments (TCP 8443, TLS); it sends them on to the
# acquirer on the Internet (TCP 443, TLS). It also serves a daily sales report to the office (TCP 8080).
ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1
ip route replace default via 192.168.20.1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=pay1 \
  -keyout /etc/nginx/pay1.key -out /etc/nginx/pay1.crt >/dev/null 2>&1
cat > /etc/nginx/sites-available/default <<'NGX'
server { listen 8443 ssl; ssl_certificate /etc/nginx/pay1.crt; ssl_certificate_key /etc/nginx/pay1.key;
         location / { return 200 "pay1 payment service: approved\n"; } }
server { listen 8080; location / { return 200 "pay1 daily sales report: 42 sales, 1234.50 total\n"; } }
NGX
systemctl enable --now nginx ssh >/dev/null 2>&1
# every 10 s, settle the last payment with the acquirer
systemd-run --unit=settle --property=Restart=always /bin/bash -c \
  'while :; do curl -sk -m 3 -o /dev/null https://203.0.113.10/authorise; sleep 10; done' >/dev/null 2>&1
true
