echo '80     PTR  www.pyite.lab.' >> /etc/nsd/0.0.10.zone
sed -i 's/ 1 3600 600 86400 300/ 2 3600 600 86400 300/' /etc/nsd/0.0.10.zone
kill -HUP $(cat /run/nsd.pid)
