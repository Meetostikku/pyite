# ws1: the monitoring workstation. Its agent fetches srv1's web page and its status page every 10 seconds.
umount /etc/resolv.conf /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ws1\n' > /etc/hostname
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
cat > /etc/systemd/system/monitor-agent.service <<'UNIT'
[Unit]
Description=Monitoring agent: srv1's web page and status page, every 10 seconds
[Service]
ExecStart=/bin/sh -c 'while :; do for p in 80 8443; do if curl -s -m 3 -o /dev/null http://192.168.1.10:$p/; then echo "port $p: ok"; else echo "port $p: no answer"; fi; done; sleep 10; done'
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now monitor-agent.service 2>/dev/null
