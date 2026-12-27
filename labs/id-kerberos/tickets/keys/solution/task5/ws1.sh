# AES only: the four AES enctypes, first in [libdefaults] (krb5.conf(5), permitted_enctypes)
sed -i '/^ *permitted_enctypes/d' /etc/krb5.conf
sed -i 's/^\[libdefaults\]$/[libdefaults]\n    permitted_enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96 aes256-cts-hmac-sha384-192 aes128-cts-hmac-sha256-128/' /etc/krb5.conf
# a fresh TGT, asked for with the new list
su - alice -c 'kdestroy; echo Alice-2026 | kinit alice' >/dev/null
su - alice -c 'kvno host/srv1.harbor.test' >/dev/null
