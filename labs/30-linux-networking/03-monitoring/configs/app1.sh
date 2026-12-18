# app1: the accounts application. It keeps two connections open to srv1's database, and sends its log
# lines to srv1 over syslog (UDP 514) every 5 seconds.
umount /etc/resolv.conf /etc/hostname 2>/dev/null
nft flush ruleset
printf 'app1\n' > /etc/hostname
ip link set eth1 mtu 1500
ip addr add 192.168.1.30/24 dev eth1
cat > /etc/systemd/system/accounts-app@.service <<'UNIT'
[Unit]
Description=Accounts application, database connection %i
[Service]
# the writer stops at its first failed write (services ignore SIGPIPE), so a lost or refused connection is retried
ExecStart=/bin/sh -c 'while :; do (while echo "SELECT 1; -- keepalive %i"; do sleep 20; done) | nc 192.168.1.10 5432 >/dev/null; sleep 2; done'
[Install]
WantedBy=multi-user.target
UNIT
cat > /etc/systemd/system/accounts-syslog.service <<'UNIT'
[Unit]
Description=Accounts application, log lines to srv1 over syslog
[Service]
ExecStart=/bin/sh -c 'n=0; while :; do n=$((n+1)); printf "<134>accounts: heartbeat %%d\n" $n | nc -u -w0 192.168.1.10 514; sleep 5; done'
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now accounts-app@1.service accounts-app@2.service accounts-syslog.service 2>/dev/null
