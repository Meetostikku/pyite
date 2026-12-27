# the master key's stash, from the lab's master password (MIT kdb5_util stash), then the KDC
for i in $(seq 30); do [ -s /var/lib/krb5kdc/principal ] && break; sleep 1; done
[ -s /etc/krb5kdc/stash ] || kdb5_util -r HARBOR.TEST -P Master-2026 stash >/dev/null 2>&1
systemctl enable --now krb5-kdc >/dev/null 2>&1
true
