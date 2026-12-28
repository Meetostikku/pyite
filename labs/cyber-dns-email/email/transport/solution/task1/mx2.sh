# Publish a TLSA record for mx2's SMTP port: usage 3 (DANE-EE: this exact key), selector 1 (the public
# key, not the whole certificate), matching type 1 (its SHA-256). mx2's TSIG key may change only this name.
h=$(openssl x509 -in /etc/postfix/tls/mx2.crt -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256 -r | cut -d' ' -f1)
nsupdate -k /root/tlsa-update.key <<NS
server 192.168.1.10
zone partner.lab
update delete _25._tcp.mx2.partner.lab. TLSA
update add _25._tcp.mx2.partner.lab. 30 TLSA 3 1 1 $h
send
NS
