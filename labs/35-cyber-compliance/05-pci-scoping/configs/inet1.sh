# inet1: the Internet. It stands in for the acquirer's payment service (TCP 443) and an ordinary web site (TCP 80).
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/24 dev eth1
ip route replace 192.168.0.0/16 via 203.0.113.1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=acquirer.example.net \
  -keyout /etc/nginx/acq.key -out /etc/nginx/acq.crt >/dev/null 2>&1
cat > /etc/nginx/sites-available/default <<'NGX'
server { listen 443 ssl; ssl_certificate /etc/nginx/acq.crt; ssl_certificate_key /etc/nginx/acq.key;
         location / { return 200 "acquirer: authorised\n"; } }
server { listen 80 default_server; location / { return 200 "www.example.com\n"; } }
NGX
systemctl enable --now nginx >/dev/null 2>&1
true
