# srv1: the office server. It serves the web (80), a status page for the monitoring agent (8443) and the
# accounts database (5432, here a stand-in that echoes what it is sent). Its firewall is from hostnet-firewall-nftables.
umount /etc/resolv.conf /etc/hostname 2>/dev/null
nft flush ruleset
printf 'srv1\n' > /etc/hostname
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 80 default_server;
    location / { default_type text/plain; return 200 "srv1 web\n"; }
}
server {
    listen 8443;
    location / { default_type text/plain; return 200 "srv1 status: ok\n"; }
}
CONF
cat > /etc/systemd/system/accounts-db.service <<'UNIT'
[Unit]
Description=Stand-in for the accounts database (echoes what clients send)
[Service]
ExecStart=/usr/bin/socat TCP-LISTEN:5432,fork,reuseaddr EXEC:/bin/cat
[Install]
WantedBy=multi-user.target
UNIT
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# srv1's firewall: drop what isn't named.
flush ruleset

table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iif "lo" accept
		meta l4proto { icmp, ipv6-icmp } accept
		tcp dport 80 accept
		ip saddr 192.168.1.30 tcp dport 5432 accept
		udp dport 514 accept
		counter comment "dropped by the policy"
	}
	chain forward {
		type filter hook forward priority filter; policy drop;
	}
	chain output {
		type filter hook output priority filter; policy accept;
	}
}
NFT
systemctl daemon-reload
systemctl enable --now nginx.service accounts-db.service nftables.service 2>/dev/null
mkdir -p /root/answers
