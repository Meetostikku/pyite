# a new machine password and a keytab that matches it: join again (adcli(8), join); safe to run twice
echo 'Harbor-Admin-2026' | adcli join --stdin-password --domain=ad.harbor.test -U administrator >/dev/null
systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
