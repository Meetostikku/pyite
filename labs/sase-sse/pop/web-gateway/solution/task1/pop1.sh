# Task 1: Squid as an explicit proxy on port 3128
cat > /etc/squid/conf.d/10-explicit.conf <<'CONF'
# the explicit proxy: clients that are told about the proxy send it every request
http_port 3128
CONF
systemctl restart squid
