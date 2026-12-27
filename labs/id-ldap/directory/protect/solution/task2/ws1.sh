curl -s -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt
update-ca-certificates >/dev/null 2>&1
