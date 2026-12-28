# ext1: a web server out on the Internet. Its page says which address each request came from.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ext1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\text1\n203.0.113.1\tgw1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/24 dev eth1
# a careless (or curious) neighbour: ext1 routes the office's private network at gw1
ip route replace 192.168.10.0/24 via 203.0.113.1
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 80 default_server;
    location / {
        default_type text/plain;
        return 200 "ext1 (on the Internet): you are $remote_addr\n";
    }
}
CONF
systemctl enable --now nginx.service 2>/dev/null
