# dnsmasq keeps answers for at most 60 seconds, so it asks upstream (and dns-sets refills the set) at
# least once a minute for a name in use; the set's timeout (10 minutes) stays longer than that.
grep -q '^max-cache-ttl=60' /etc/dnsmasq-br1.conf || echo 'max-cache-ttl=60' >> /etc/dnsmasq-br1.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done
dnsmasq --conf-file=/etc/dnsmasq-br1.conf
true
