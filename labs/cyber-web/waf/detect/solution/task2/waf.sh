# Task 2: ModSecurity with CRS at paranoia level 1, detection only, audit log in JSON
[ -f /etc/nginx/crs-setup.conf ] || cp /usr/share/modsecurity-crs4/crs-setup.conf.example /etc/nginx/crs-setup.conf
sed -i -e 's|^#include crs-setup.conf$|include crs-setup.conf|' \
       -e 's|^#include /usr/share/modsecurity-crs4/rules/\*.conf$|include /usr/share/modsecurity-crs4/rules/*.conf|' \
       /etc/nginx/modsecurity_includes.conf
sed -i -e 's/^SecRuleEngine .*/SecRuleEngine DetectionOnly/' -e 's/^SecAuditLogParts .*/SecAuditLogParts ABCFHZ/' /etc/nginx/modsecurity.conf
grep -q '^SecAuditLogFormat JSON' /etc/nginx/modsecurity.conf || echo 'SecAuditLogFormat JSON' >> /etc/nginx/modsecurity.conf
grep -q 'modsecurity on;' /etc/nginx/sites-available/shop || sed -i \
  's|^    server_name waf;$|    server_name waf;\n\n    modsecurity on;\n    modsecurity_rules_file /etc/nginx/modsecurity_includes.conf;|' \
  /etc/nginx/sites-available/shop
mkdir -p /root/waf
grep -qx cmd-semicolon /root/waf/missed.txt 2>/dev/null || echo cmd-semicolon >> /root/waf/missed.txt
nginx -t && systemctl reload nginx.service && sleep 1
