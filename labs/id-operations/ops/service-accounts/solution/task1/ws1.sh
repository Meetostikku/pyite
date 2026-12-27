# Keycloak makes the office's setup in the background after the lab starts: wait for it (at most 5 min)
wait-keycloak 300 </dev/null
# the accounts that sign in without being a person: every service account (the svc- names, wherever they sit;
# the description says what each is for), the computer accounts, and r1's own local account
mkdir -p /root/answers
A=(-H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026)
samba-tool ou listobjects OU=Services "${A[@]}" 2>/dev/null
samba-tool computer list "${A[@]}" 2>/dev/null
{ samba-tool user list "${A[@]}" 2>/dev/null | grep '^svc-' | grep -vx svc-keycloak2; echo srv1; echo admin; } > /root/answers/service-accounts
cat /root/answers/service-accounts
