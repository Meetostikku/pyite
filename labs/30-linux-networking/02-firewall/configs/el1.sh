# el1: the office's AlmaLinux web server. firewalld runs from boot, as on any Red Hat family install.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft delete table ip nat 2>/dev/null  # the container runtime's own DNS rules
printf 'el1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tel1\n192.168.10.10\tsrv1\n192.168.10.20\tws1\n192.168.10.1\tgw1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.10.11/24 dev eth1
ip route replace default via 192.168.10.1
cat > /etc/nginx/nginx.conf <<'CONF'
user nginx;
worker_processes 1;
error_log /var/log/nginx/error.log notice;
pid /run/nginx.pid;
events { worker_connections 256; }
http {
    access_log /var/log/nginx/access.log;
    # the web site
    server {
        listen 80 default_server;
        location / {
            default_type text/plain;
            return 200 "el1: you are $remote_addr, X-Forwarded-For: $http_x_forwarded_for\n";
        }
    }
    # the developers' new application
    server {
        listen 8080;
        location / {
            default_type text/plain;
            return 200 "el1 app on 8080: you are $remote_addr\n";
        }
    }
}
CONF
systemctl enable --now nginx.service sshd.service 2>/dev/null
