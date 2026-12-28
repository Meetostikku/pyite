# brute-force detection locks an account after 5 failures; passwords need 12 characters and may not be the username
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh update realms/harbor -s bruteForceProtected=true -s failureFactor=5 -s 'passwordPolicy=length(12) and notUsername'
