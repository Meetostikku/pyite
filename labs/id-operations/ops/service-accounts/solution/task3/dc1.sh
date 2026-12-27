# one group for every service account, so policies can name them all at once
samba-tool group show service-accounts >/dev/null 2>&1 || samba-tool group add service-accounts --groupou=OU=Services --description="accounts programs sign in with"
for s in svc-keycloak svc-radius svc-tacacs; do
  samba-tool group listmembers service-accounts | grep -qx $s || samba-tool group addmembers service-accounts $s
done
