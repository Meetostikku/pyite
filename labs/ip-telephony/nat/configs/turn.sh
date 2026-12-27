#!/bin/bash
# turn: the head office's STUN and TURN server (coturn) at the edge of its network (the DMZ behind r1).
# It answers STUN Binding requests from anyone, and relays media for users with a password (TURN, RFC 8656).
ip addr add 10.0.20.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.20.1
mkdir -p /etc/coturn
cat > /etc/coturn/turnserver.conf <<'CONF'
# STUN and TURN on the lab address, UDP and TCP port 3478
listening-ip=10.0.20.10
listening-port=3478
# relayed addresses: 10.0.20.10, a port from 49152 to 49199 for each allocation
relay-ip=10.0.20.10
min-port=49152
max-port=49199
# TURN asks for a username and password (the long-term credential mechanism); STUN Binding asks for none
lt-cred-mech
realm=pyite.lab
user=alice:turn-secret
fingerprint
# no TLS or DTLS listeners, no telnet admin interface
no-tls
no-dtls
no-cli
no-stdout-log
log-file=/var/log/turnserver.log
simple-log
verbose
CONF
setsid turnserver -c /etc/coturn/turnserver.conf </dev/null >/dev/null 2>&1 &
