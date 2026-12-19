# Task 1: an ACME provisioner on the lab CA, issuing 24-hour certificates; SIGHUP makes step-ca read it
step ca provisioner add acme --type ACME --x509-default-dur 24h --x509-max-dur 24h 2>/dev/null || true
kill -HUP $(pidof step-ca)
sleep 1
