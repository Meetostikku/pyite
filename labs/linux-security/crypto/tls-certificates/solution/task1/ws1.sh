# Task 1: the office root CA and an intermediate (issuing) CA it signs, on ws1
mkdir -p /root/ca && cd /root/ca || exit 1
umask 077
[ -s root.key ] || openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out root.key
[ -s root.crt ] || openssl req -x509 -new -key root.key -sha256 -days 3650 \
  -subj "/O=Office/CN=Office Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -out root.crt
cat > ca.ext <<'EXT'
[ issuing_ca ]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always

[ server ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:srv1.office.test
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
EXT
[ -s inter.key ] || openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out inter.key
[ -s inter.csr ] || openssl req -new -key inter.key -subj "/O=Office/CN=Office Issuing CA 1" -out inter.csr
openssl verify -CAfile root.crt inter.crt >/dev/null 2>&1 || \
  openssl x509 -req -in inter.csr -CA root.crt -CAkey root.key -days 1825 -sha256 \
    -extfile ca.ext -extensions issuing_ca -out inter.crt
chmod 600 root.key inter.key
