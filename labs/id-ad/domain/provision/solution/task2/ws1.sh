for i in $(seq 60); do host -t SRV _kerberos._udp.ad.harbor.test >/dev/null 2>&1 && break; sleep 2; done
echo 'Harbor-Admin-2026' | kinit administrator >/dev/null
