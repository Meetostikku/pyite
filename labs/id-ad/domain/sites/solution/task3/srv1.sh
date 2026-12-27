# SSSD finds its site again at start: restart it, and look up a user so it picks a DC
systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
true
