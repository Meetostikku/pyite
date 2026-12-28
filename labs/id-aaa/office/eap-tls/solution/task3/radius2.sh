# Task 3: radius2 loads the new CRL, as radius1 does
R=/etc/freeradius/3.0
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
systemctl restart freeradius
