# srv1: the office server, restarted last night. Its network is netplan with systemd-networkd, its names come
# from ns1 through systemd-resolved, its firewall is nftables, and it serves the web (80) and reports (8443).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1.lab.example srv1\n\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
ip link set eth1 mtu 1500
systemctl start systemd-udevd
udevadm trigger --subsystem-match=net --action=add --settle
mkdir -p /etc/netplan
cat > /etc/netplan/50-srv1.yaml <<'YAML'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth1:
      addresses: [192.168.1.10/24]
      routes:
        - to: default
          via: 192.168.1.1
        - to: 192.168.5.0/24
          via: 192.168.1.254
      nameservers:
        addresses: [192.168.2.10]
        search: [lab.example]
YAML
chmod 600 /etc/netplan/50-srv1.yaml
sed -i 's/^hosts:.*/hosts:          files/' /etc/nsswitch.conf
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 80 default_server;
    location / { default_type text/plain; return 200 "srv1 web\n"; }
}
server {
    listen 8443;
    location / { default_type text/plain; return 200 "srv1 reports: December figures\n"; }
}
CONF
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
		ip saddr 192.168.1.0/24 tcp dport { 22, 8443 } accept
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
systemctl enable --now systemd-resolved.service systemd-networkd.service nginx.service ssh.service nftables.service 2>/dev/null
netplan apply 2>/dev/null
