# JSON audit logging: sign-ins (auth_json_audit at 3, successes too) and directory changes (dsdb_json_audit at 5)
grep -q 'auth_json_audit' /etc/samba/smb.conf || sed -i '/^\[global\]/a \	log level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log' /etc/samba/smb.conf
systemctl restart samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
# no machine accounts for plain users: ms-DS-MachineAccountQuota 0 on the domain object
export KRB5CCNAME=FILE:/tmp/admin-t5
echo Harbor-Admin-2026 | kinit administrator >/dev/null
printf 'dn: DC=ad,DC=harbor,DC=test\nchangetype: modify\nreplace: ms-DS-MachineAccountQuota\nms-DS-MachineAccountQuota: 0\n' > /tmp/maq.ldif
ldbmodify -H ldap://dc1.ad.harbor.test --use-kerberos=required /tmp/maq.ldif </dev/null
kdestroy
