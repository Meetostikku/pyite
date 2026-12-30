# Task 1: name the protocol versions in the policy file: TLS 1.2 and 1.3 only
cat > /etc/nginx/tls-policy.conf <<'NG'
# TLS settings for every site on waf.
ssl_protocols TLSv1.2 TLSv1.3;
ssl_prefer_server_ciphers on;
# 2025-03 (ticket OPS-112): the warehouse's old handheld scanners could not connect. Lowered OpenSSL's
# security level so they can.
ssl_ciphers HIGH:!aNULL:!MD5:@SECLEVEL=0;
NG
nginx -t && nginx -s reload && sleep 1
