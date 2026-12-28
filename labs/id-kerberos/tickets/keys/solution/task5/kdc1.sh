# AES only: the four AES enctypes, first in [libdefaults] (krb5.conf(5), permitted_enctypes)
sed -i '/^ *permitted_enctypes/d' /etc/krb5.conf
sed -i 's/^\[libdefaults\]$/[libdefaults]\n    permitted_enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96 aes256-cts-hmac-sha384-192 aes128-cts-hmac-sha256-128/' /etc/krb5.conf
systemctl restart krb5-kdc
sleep 2
