# ws1: alice's workstation. alice is the SSH client in every lab of this series.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
# --- lab 3 (transfer): a report to copy, and a small web site to keep in step with srv1
mkdir -p /home/alice/reports /home/alice/site/img
printf 'month,visitors\noctober,412\nnovember,388\n' > /home/alice/reports/visitors.csv
printf '<h1>Office intranet</h1>\n' > /home/alice/site/index.html
printf 'body { font-family: sans-serif; }\n' > /home/alice/site/style.css
printf 'logo placeholder\n' > /home/alice/site/img/logo.txt
touch -d '2026-11-02 09:00' /home/alice/site/index.html /home/alice/site/style.css /home/alice/site/img/logo.txt /home/alice/reports/visitors.csv
chown -R alice:alice /home/alice/reports /home/alice/site
# --- lab 3 (tunnels): alice's draft page, on ws1's loopback address only
cat > /etc/systemd/system/draft.socket <<'X'
[Unit]
Description=alice's draft page (loopback only)
[Socket]
ListenStream=127.0.0.1:8000
Accept=yes
[Install]
WantedBy=sockets.target
X
cat > /etc/systemd/system/draft@.service <<'X'
[Unit]
Description=alice's draft page reply
[Service]
StandardInput=socket
StandardOutput=socket
ExecStart=/bin/sh -c 'while read -r l; do [ "$l" = "$(printf "\r")" ] && break; [ -z "$l" ] && break; done; printf "HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nws1 draft: new holiday rota, not published yet\n"'
X
systemctl daemon-reload
systemctl enable --now draft.socket >/dev/null 2>&1
true
