rm -f /etc/ld.so.preload /etc/faketimerc
systemctl restart sssd ssh
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
