# ws1: the administrator's workstation (ldap-utils).
ip link set eth1 mtu 1500
ip addr add 10.20.0.31/24 dev eth1
# lab plumbing: the office's full names
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts
# lab plumbing: ws1's LDAP client settings
if [ ! -f /etc/ssl/certs/harbor-ca-2025.pem ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/O=PYITE lab/CN=Harbor lab CA 2025" \
    -keyout /dev/null -out /etc/ssl/certs/harbor-ca-2025.pem 2>/dev/null
  printf '\n# Harbor directory\nTLS_CACERT\t/etc/ssl/certs/harbor-ca-2025.pem\n' >> /etc/ldap/ldap.conf
fi
# lab plumbing: the lab CA's certificate in the system's store
setsid sh -c 'for i in $(seq 120); do  # leak-ok: 120
  curl -sf -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt && break; sleep 1
done; update-ca-certificates >/dev/null 2>&1' >/dev/null 2>&1 < /dev/null &
true
