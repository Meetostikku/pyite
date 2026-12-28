# a second kdc line for HARBOR.TEST, after kdc1's (krb5.conf(5), [realms])
grep -q '^ *kdc = kdc2.harbor.test' /etc/krb5.conf || sed -i 's/^\( *\)kdc = kdc1.harbor.test$/&\n\1kdc = kdc2.harbor.test/' /etc/krb5.conf
su - alice -c 'kdestroy; echo Alice-2026 | kinit alice' >/dev/null 2>&1
true
