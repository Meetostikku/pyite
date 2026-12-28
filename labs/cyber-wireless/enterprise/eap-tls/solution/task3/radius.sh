#!/bin/sh
# Task 3: put laptop2's certificate on the CRL. FreeRADIUS reads the CA+CRL from one file.
cp /etc/raddb/certs/crl-revoked.pem /etc/raddb/certs/crl.pem
cat /etc/raddb/certs/ca.pem /etc/raddb/certs/crl.pem > /etc/raddb/certs/ca-crl.pem
chgrp radius /etc/raddb/certs/ca-crl.pem 2>/dev/null || true
pkill -x radiusd 2>/dev/null; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
