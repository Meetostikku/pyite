# Task 3: ModSecurity's messages go to nginx's error log for this site, kept on waf and sent to log1 by syslog
grep -q 'error_log syslog:' /etc/nginx/sites-available/shop || sed -i \
  's|^    modsecurity on;$|    error_log /var/log/nginx/shop-error.log info;\n    error_log syslog:server=192.168.40.10:514,tag=waf info;\n\n    modsecurity on;|' \
  /etc/nginx/sites-available/shop
nginx -t && systemctl reload nginx.service && sleep 1
