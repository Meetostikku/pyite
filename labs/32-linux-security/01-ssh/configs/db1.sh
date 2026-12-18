# db1: the database server on the back LAN. Its status page listens on 127.0.0.1 only.
ip link set eth1 mtu 1500
ip addr add 10.0.2.10/24 dev eth1
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
echo 'alice:tulip-meadow-42' | chpasswd
# --- lab 3 (tunnels): a tiny status page, one short reply per connection, on the loopback address only
cat > /etc/systemd/system/dbstatus.socket <<'X'
[Unit]
Description=db1 status page (loopback only)
[Socket]
ListenStream=127.0.0.1:8080
Accept=yes
[Install]
WantedBy=sockets.target
X
cat > /etc/systemd/system/dbstatus@.service <<'X'
[Unit]
Description=db1 status page reply
[Service]
StandardInput=socket
StandardOutput=socket
ExecStart=/bin/sh -c 'while read -r l; do [ "$l" = "$(printf "\r")" ] && break; [ -z "$l" ] && break; done; printf "HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\ndb1 status: inventory database up, 3 tables, last backup 02:00\n"'
X
systemctl daemon-reload
systemctl enable --now dbstatus.socket >/dev/null 2>&1
ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1
true
