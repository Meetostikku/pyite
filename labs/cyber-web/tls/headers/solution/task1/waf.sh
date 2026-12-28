# Task 1: the security headers move to one file of their own; HSTS now also covers subdomains of shop.pyite.lab
cat > /etc/nginx/security-headers.conf <<'NG'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
NG
cat > /etc/nginx/http.d/shop.conf <<'NG'
map $ssl_client_s_dn $admin_allowed {
    "CN=alice@pyite.lab"  1;
    default               0;
}
server {
    listen 80;
    server_name shop.pyite.lab;
    location /.well-known/acme-challenge/ {
        root /var/www/acme;
    }
    location / {
        return 301 https://shop.pyite.lab$request_uri;
    }
}
server {
    listen 443 ssl;
    server_name shop.pyite.lab;
    ssl_certificate     /etc/lego/certificates/shop.pyite.lab.crt;
    ssl_certificate_key /etc/lego/certificates/shop.pyite.lab.key;
    include /etc/nginx/tls-policy.conf;
    include /etc/nginx/security-headers.conf;
    ssl_client_certificate /etc/pyite/root.crt;
    ssl_verify_client optional;
    ssl_verify_depth 2;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_cookie_flags token secure;
    location / {
        proxy_pass http://shop:3000;
    }
    location ~* ^/rest/user/authentication-details {
        if ($ssl_client_verify != SUCCESS) {
            return 403 "a client certificate from the lab CA is required\n";
        }
        if ($admin_allowed = 0) {
            return 403 "this certificate may not read the user list\n";
        }
        proxy_pass http://shop:3000;
    }
}
NG
nginx -t && nginx -s reload && sleep 1
