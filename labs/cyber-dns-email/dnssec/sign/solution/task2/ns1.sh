cat > /var/bind/pyite.lab.zone <<'ZONE'
$TTL 60
@      SOA  ns1.pyite.lab. admin.pyite.lab. 2 3600 600 86400 60
@      NS   ns1
@      MX   10 mail
ns1    A    10.0.0.4
www    A    10.0.0.80
mail   A    10.0.0.25
ZONE
rndc reload pyite.lab
