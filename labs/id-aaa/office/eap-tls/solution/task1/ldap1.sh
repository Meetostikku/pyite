# Task 1: the office CA issues carol's and dave's laptop certificates (clientAuth) and an empty CRL
D=/etc/pyite/ca; cd $D
mkdir -p issued; touch index.txt; [ -f crlnumber ] || echo 1000 > crlnumber
cat > ca.cnf <<'CNF'
[ ca ]
default_ca = harbor
[ harbor ]
dir = /etc/pyite/ca
database = $dir/index.txt
new_certs_dir = $dir/issued
certificate = $dir/ca.crt
private_key = $dir/ca.key
serial = $dir/ca.srl
crlnumber = $dir/crlnumber
default_md = sha256
default_days = 30
default_crl_days = 7
policy = any
unique_subject = no
[ any ]
organizationName = optional
commonName = supplied
[ client ]
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = clientAuth
CNF
for u in carol dave; do
  [ -f $u.crt ] && continue
  openssl req -newkey rsa:2048 -nodes -subj "/O=PYITE lab/CN=$u" -keyout $u.key -out $u.csr
  openssl ca -batch -config ca.cnf -extensions client -in $u.csr -out $u.crt
done
openssl ca -config ca.cnf -gencrl -out crl.pem
install -d -m 755 /srv/lab-certs/pc1; cp carol.key carol.crt dave.key dave.crt ca.crt /srv/lab-certs/pc1/
chmod 644 /srv/lab-certs/pc1/*
cp crl.pem /var/www/html/crl.pem
grep -q 'location /pc1/' /etc/nginx/sites-enabled/lab-certs || \
  sed -i 's|  location / { deny all; }|  location /pc1/ { allow 10.60.10.10; allow 10.60.30.10; deny all; }\n  location / { deny all; }|' /etc/nginx/sites-enabled/lab-certs
systemctl reload nginx
