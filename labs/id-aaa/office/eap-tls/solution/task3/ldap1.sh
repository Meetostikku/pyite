# Task 3: dave's certificate is revoked (keyCompromise) and a new CRL published
cd /etc/pyite/ca
grep -q '^R.*CN=dave' index.txt || openssl ca -config ca.cnf -revoke dave.crt -crl_reason keyCompromise
openssl ca -config ca.cnf -gencrl -out crl.pem
cp crl.pem /var/www/html/crl.pem
