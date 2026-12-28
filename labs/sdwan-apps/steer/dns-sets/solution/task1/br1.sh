# A set of addresses with a timeout, filled from the answers br1's resolver gets for the SaaS names
nft add set inet steer saas_v4 '{ type ipv4_addr; flags timeout; timeout 10m; }'
cat > /etc/dns-sets.conf <<'CONF'
nftset=/video.example/payroll.example/docs.example/4#inet#steer#saas_v4
CONF
dns-sets start >/dev/null
kill -HUP "$(pidof dnsmasq)"   # empty dnsmasq's cache, so the next lookups are answered from upstream
true
