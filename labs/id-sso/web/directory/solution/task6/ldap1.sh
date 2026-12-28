# hank has left: his password ends on Dec 1 (the password policy overlay then refuses his bind); his entry stays
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 >/dev/null <<'LDIF'
dn: uid=hank,ou=people,dc=harbor,dc=test
changetype: modify
replace: pwdEndTime
pwdEndTime: 20261201000000Z
LDIF
