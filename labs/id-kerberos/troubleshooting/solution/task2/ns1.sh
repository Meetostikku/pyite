sed -i 's/^22      IN PTR oldweb.harbor.test./22      IN PTR web1.harbor.test./; s/( 1 3600/( 2 3600/' /etc/bind/db.10.30.0
systemctl restart named
