# JSON audit logging: sign-ins (auth_json_audit at 3, successes too) and directory changes (dsdb_json_audit at 5)
grep -q 'auth_json_audit' /etc/samba/smb.conf || sed -i '/^\[global\]/a \	log level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log' /etc/samba/smb.conf
systemctl restart samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
