# a second kdc line for HARBOR.TEST, after kdc1's (krb5.conf(5), [realms])
grep -q '^ *kdc = kdc2.harbor.test' /etc/krb5.conf || sed -i 's/^\( *\)kdc = kdc1.harbor.test$/&\n\1kdc = kdc2.harbor.test/' /etc/krb5.conf
# kdc1 goes down for maintenance
systemctl stop krb5-kdc krb5-admin-server
