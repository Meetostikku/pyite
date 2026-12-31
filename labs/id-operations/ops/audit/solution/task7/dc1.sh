# Samba's audit of changes to the directory: every modification, password and account-control change, and
# group membership change, at level 5 of its classes (smb.conf(5), log level)
grep -q 'dsdb_audit' /etc/samba/smb.conf || sed -i -E 's/^([[:space:]]*log level = .*auth_audit:3)$/\1 dsdb_audit:5 dsdb_password_audit:5 dsdb_group_audit:5/' /etc/samba/smb.conf
sed -i -E 's/^([[:space:]]*logging = syslog)@3/\1@5/' /etc/samba/smb.conf
testparm -s 2>/dev/null | grep -E 'log level|logging'
systemctl restart samba-ad-dc
for i in $(seq 90); do samba-tool domain info 10.60.0.11 >/dev/null 2>&1 && break; sleep 2; done
# a change to record: alice, already disabled, is enabled and disabled again (the reference
# solution's stand-in for the learner's office-probe run)
# over LDAP, as office-probe does from ws1: the audit is written by the samba server, so a change samba-tool
# makes straight in the database file (without -H) never reaches it
L="-H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026"
# domain info above answers over CLDAP before samba takes signed-in LDAP changes; a change sent too early fails,
# and nothing is audited (#2896). Wait for a signed-in LDAP read, then make sure each change really went in.
for i in $(seq 60); do samba-tool user show alice $L >/dev/null 2>&1 && break; sleep 3; done
for step in enable disable; do
  ok=; for i in $(seq 10); do samba-tool user $step alice $L >/tmp/t7-$step 2>&1 && { ok=1; break; }; sleep 3; done
  cat /tmp/t7-$step
  [ -n "$ok" ] || { echo "dc1 refused samba-tool user $step alice (above)"; exit 1; }
  sleep 2
done
