# Task 2: Mozilla's "intermediate" profile (guidelines 6.0): ECDHE with AES-GCM or ChaCha20-Poly1305, the
# client's order, and Mozilla's key exchange groups, the post-quantum hybrid first
cat > /etc/nginx/tls-policy.conf <<'NG'
# TLS settings for every site on waf: Mozilla's "intermediate" profile, guidelines 6.0.
ssl_protocols TLSv1.2 TLSv1.3;
ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;
ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305;
ssl_prefer_server_ciphers off;
NG
nginx -t && nginx -s reload && sleep 1
