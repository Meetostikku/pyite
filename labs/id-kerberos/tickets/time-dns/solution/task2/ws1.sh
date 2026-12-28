printf 'server ns1.harbor.test iburst\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony >/dev/null 2>&1; systemctl restart chrony
for i in $(seq 30); do chronyc -n sources 2>/dev/null | grep -q '^\^\* *10\.30\.0\.2 ' && break; sleep 2; done
