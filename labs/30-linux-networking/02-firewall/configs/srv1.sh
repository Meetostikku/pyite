# srv1: the office's Debian web server. It answers HTTP and SSH, and has no firewall yet.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset                    # the container runtime's own DNS rules; this host has no firewall yet
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1\n192.168.10.11\tel1\n192.168.10.20\tws1\n192.168.10.1\tgw1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.10.10/24 dev eth1
ip route replace default via 192.168.10.1
# the page says who asked, and who a proxy says it asked for
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    location / {
        default_type text/plain;
        return 200 "srv1: you are $remote_addr, X-Forwarded-For: $http_x_forwarded_for\n";
    }
}
CONF
systemctl enable --now nginx.service ssh.service 2>/dev/null
