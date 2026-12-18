ip addr add 203.0.113.10/24 dev eth1
ip route replace default via 203.0.113.2
ip -6 route del default dev eth0 2>/dev/null
# port 8000: a "what is my address?" service, like the ones on the Internet
cat > /usr/local/bin/whoami-http <<'SH'
#!/bin/sh
read -r _request
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nyou are %s port %s\n' "$SOCAT_PEERADDR" "$SOCAT_PEERPORT"
SH
# port 8443: the partner's market-data service. It serves only the one address the partner
# agreed with you, 203.0.113.20, and tells everyone else which address it saw.
cat > /usr/local/bin/partner-api <<'SH'
#!/bin/sh
read -r _request
if [ "$SOCAT_PEERADDR" = 203.0.113.20 ]; then
  printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\nwelcome 203.0.113.20: market data follows\n'
else
  printf 'HTTP/1.0 403 Forbidden\r\nContent-Type: text/plain\r\n\r\ndenied: %s is not on the allowlist\n' "$SOCAT_PEERADDR"
fi
SH
chmod +x /usr/local/bin/whoami-http /usr/local/bin/partner-api
setsid socat TCP4-LISTEN:8000,fork,reuseaddr EXEC:/usr/local/bin/whoami-http >/dev/null 2>&1 < /dev/null &
setsid socat TCP4-LISTEN:8443,fork,reuseaddr EXEC:/usr/local/bin/partner-api >/dev/null 2>&1 < /dev/null &
