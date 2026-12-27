# Task 1: the rule engine may now block: a request whose anomaly score reaches the threshold gets 403
sed -i 's/^SecRuleEngine .*/SecRuleEngine On/' /etc/nginx/modsecurity.conf
nginx -t && systemctl reload nginx.service && sleep 1
