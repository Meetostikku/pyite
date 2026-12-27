su - alice -c 'klist -s || echo Alice-2026 | kinit alice' >/dev/null 2>&1
su - alice -c 'ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new guest@kdc3.partner.test id' >/dev/null 2>&1
true
