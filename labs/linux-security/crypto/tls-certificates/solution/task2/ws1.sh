# Task 2 (ws1 side): fetch srv1's request, issue it from the intermediate CA, send back the certificate and chain
cd /root/ca || exit 1
O="-o BatchMode=yes"
scp $O alice@192.168.1.10:/srv/drop/srv1.csr srv1.csr
openssl x509 -req -in srv1.csr -CA inter.crt -CAkey inter.key -days 90 -sha256 \
  -extfile ca.ext -extensions server -out srv1.crt
scp $O srv1.crt inter.crt alice@192.168.1.10:/srv/drop/
