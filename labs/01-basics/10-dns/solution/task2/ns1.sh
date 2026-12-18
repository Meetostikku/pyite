cat >> /etc/nsd/pyite.lab.zone <<'ZONE'
shop   CNAME www
@      MX   10 mail
mail   A    10.0.0.25
ZONE
sed -i 's/ 1 3600 600 86400 300/ 2 3600 600 86400 300/' /etc/nsd/pyite.lab.zone
kill -HUP $(cat /run/nsd.pid)
