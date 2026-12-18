# Task 2 (srv1 side): a key and a certificate signing request for srv1.office.test, left in /srv/drop for ws1
mkdir -p /etc/ssl/office && cd /etc/ssl/office || exit 1
umask 077
[ -s srv1.key ] || openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out srv1.key
umask 022
[ -s srv1.csr ] || openssl req -new -key srv1.key -subj "/O=Office/CN=srv1.office.test" -out srv1.csr
cp srv1.csr /srv/drop/srv1.csr
