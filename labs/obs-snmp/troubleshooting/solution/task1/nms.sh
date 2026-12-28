# Ticket 1: SNMPv1 can't carry a Counter64 (RFC 3584 §4.2.2.1): speak v2c
sed -i 's/^V=-v1 /V=-v2c /' /usr/local/bin/poll-rate
