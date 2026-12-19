# Ticket 2: /search gets the WAF back. Instead of the engine off for every page that starts with /search, the two
# rules that blocked customers' searches are removed from the one argument q, on /search only.
f=/etc/nginx/waf/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf
sed -i -e 's|^SecRule REQUEST_FILENAME "@beginsWith /search" \\$|SecRule REQUEST_FILENAME "@streq /search" \\|' \
       -e 's|ctl:ruleEngine=Off"$|ctl:ruleRemoveTargetById=942440;ARGS:q,ctl:ruleRemoveTargetById=942390;ARGS:q"|' $f
nginx -t && systemctl reload nginx.service && sleep 1
