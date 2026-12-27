# frank's address changes in the directory, the only place it is kept
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 >/dev/null <<'LDIF'
dn: uid=frank,ou=people,dc=harbor,dc=test
changetype: modify
replace: mail
mail: frank.shore@harbor.test
LDIF
