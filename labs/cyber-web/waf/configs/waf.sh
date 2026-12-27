# waf: the shop's reverse proxy, a Debian host in the DMZ. nginx, ModSecurity v3 and the OWASP Core Rule Set
# (CRS) 4.25 are installed but nothing is configured: building it is the series' work.
#   nginx's ModSecurity module   /etc/nginx/modules-enabled/50-mod-http-modsecurity.conf (loaded)
#   ModSecurity's settings       /etc/nginx/modsecurity.conf (SecRuleEngine DetectionOnly, audit log)
#   what the WAF loads           /etc/nginx/modsecurity_includes.conf
#   CRS                          /usr/share/modsecurity-crs4 (crs-setup.conf.example, rules/)
ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1
ip route add default via 192.168.20.1
rm -f /etc/nginx/sites-enabled/default
mkdir -p /root/waf
# The findings of the shop's security review and this series, for websec-waf-limits: for each, what the WAF did and where
# the fix belongs (code, waf or firewall). The ? are yours to fill in.
cat > /root/waf/decisions.md <<'MD'
| finding | what the WAF did | fix belongs in |
|---|---|---|
| sqli-login | ? | ? |
| cmd-semicolon | ? | ? |
| idor | ? | ? |
| coupon | ? | ? |
| direct | ? | ? |
MD
