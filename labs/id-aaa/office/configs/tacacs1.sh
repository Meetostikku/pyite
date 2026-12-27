# tacacs1: the office's TACACS+ server, tac_plus-ng (installed in pyite/ident from source). Nothing runs yet: the
# lab writes its configuration and starts it. Lab-only test values for every key and password.
ip link set eth1 mtu 1500
ip addr add 10.60.0.13/24 dev eth1
ip route replace default via 10.60.0.1 dev eth1
install -d -m 750 /etc/tac_plus-ng /var/log/tac_plus-ng
# the office CA (public), so the LDAP back end can check ldap1's certificate
for i in $(seq 90); do curl -fs -o /etc/tac_plus-ng/harbor-ca.crt http://ldap1/ca.crt && break; sleep 2; done
true
