# Task 1: a layer 7 load balancer: HAProxy ends the client's connection and opens its own to a
# healthy backend, adding the client's address in X-Forwarded-For
cat > /etc/haproxy/haproxy.cfg <<'CFG'
global
    stats socket /run/haproxy.sock mode 600 level admin
defaults
    mode http
    timeout connect 2s
    timeout client 10s
    timeout server 10s
frontend web
    bind :8080
    option forwardfor
    default_backend app
backend app
    balance roundrobin
    option httpchk GET /
    server app1 10.20.2.10:8080 check inter 2s fall 2 rise 2
    server app2 10.20.2.11:8080 check inter 2s fall 2 rise 2
frontend stats
    bind 127.0.0.1:8404
    stats uri /stats
    stats refresh 2s
CFG
pkill haproxy 2>/dev/null; for i in $(seq 50); do pgrep -x haproxy >/dev/null || break; sleep 0.2; done
haproxy -D -f /etc/haproxy/haproxy.cfg
