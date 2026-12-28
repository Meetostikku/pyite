grep -q '^files ' /etc/bind/db.harbor.test || printf 'files   IN CNAME srv1.harbor.test.\n' >> /etc/bind/db.harbor.test
sed -i 's/( 1 3600/( 2 3600/' /etc/bind/db.harbor.test
systemctl restart named
