# SSSD lets a domain user log in only if this filter matches them (sssd-ad(5), ad_access_filter): not a service account
for i in $(seq 30); do samba-tool group show service-accounts -H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026 >/dev/null 2>&1 && break; sleep 2; done
grep -q '^ad_access_filter' /etc/sssd/sssd.conf || sed -i '/^access_provider = ad/a ad_access_filter = (!(memberOf=CN=service-accounts,OU=Services,DC=ad,DC=harbor,DC=test))' /etc/sssd/sssd.conf
systemctl restart sssd; sss_cache -E
sssctl user-checks -a acct -s sshd svc-keycloak@ad.harbor.test 2>&1 | tail -3
