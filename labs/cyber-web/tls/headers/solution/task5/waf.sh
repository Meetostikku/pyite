# Task 5: enforce the directives the shop can take; keep watching the stricter candidate
cat > /etc/nginx/security-headers.conf <<'NG'
# Security headers for shop.pyite.lab's HTTPS site. Included at the server level, and again in any location
# that adds a header of its own: add_header is inherited only by a level that has none of its own.
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
# hide the shop's own copies, so each header is sent once, with waf's value, on every answer
proxy_hide_header X-Content-Type-Options;
proxy_hide_header X-Frame-Options;
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
# enforced: no framing by other sites, no plugin content, no <base> pointing elsewhere
add_header Content-Security-Policy "frame-ancestors 'self'; object-src 'none'; base-uri 'self'" always;
# the stricter policy, only watched: browsers report what it would block, and block nothing
add_header Content-Security-Policy-Report-Only "default-src 'self'; object-src 'none'; base-uri 'self'" always;
NG
nginx -t && nginx -s reload && sleep 1
