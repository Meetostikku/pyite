ip addr add 198.51.100.10/24 dev eth1
ip route replace default via 198.51.100.1
ip -6 route del default dev eth0 2>/dev/null
# a "what is my address?" service, like the ones on the Internet: it answers each request
# with the source address and port the connection arrived from
cat > /usr/local/bin/whoami-http <<'SH'
#!/bin/sh
read -r _request
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nyou are %s port %s\n' "$SOCAT_PEERADDR" "$SOCAT_PEERPORT"
SH
chmod +x /usr/local/bin/whoami-http
setsid socat TCP4-LISTEN:8000,fork,reuseaddr EXEC:/usr/local/bin/whoami-http >/dev/null 2>&1 < /dev/null &
