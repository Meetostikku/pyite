# Task 1: block a URL category from a local list
cat > /etc/squid/conf.d/30-categories.conf <<'CONF'
# URL categories are lists of domains (/etc/squid/categories/); a leading dot means the domain and every name under it
acl cat_gambling dstdomain "/etc/squid/categories/gambling"
http_access deny cat_gambling
CONF
systemctl restart squid
