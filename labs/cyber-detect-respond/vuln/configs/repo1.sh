# repo1: the site's package mirror. nginx serves /opt/pyite/pkg/37/fixed as a dnf repository: the fixed sudo
# and git-core, as AlmaLinux signed them, and the repodata createrepo_c wrote for them (both baked into the
# image, so the lab runs offline). It holds only what the site has tested, not all of AlmaLinux.
ip link set eth1 mtu 1500
ip addr add 192.168.1.5/24 dev eth1 2>/dev/null
cat > /etc/nginx/nginx.conf <<'NGINX'
user nginx;
worker_processes 1;
error_log /var/log/nginx/error.log;
pid /run/nginx.pid;
events { worker_connections 64; }
http {
    include /etc/nginx/mime.types;
    access_log /var/log/nginx/access.log;
    server {
        listen 80 default_server;
        root /opt/pyite/pkg/37/fixed;
        autoindex on;
    }
}
NGINX
systemctl restart nginx.service
# the host firewall (firewalld) lets in SSH only, as installed; the mirror's clients need HTTP too
firewall-cmd -q --add-service=http && firewall-cmd -q --permanent --add-service=http
true
