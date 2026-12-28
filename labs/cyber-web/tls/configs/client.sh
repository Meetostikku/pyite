# client: a customer's computer on the internet side, where alice shops. curl and openssl s_client stand in
# for her browser.
#   eth1 192.168.1.10/24, gateway fw1
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.1.10/24 dev eth1
ip route add default via 192.168.1.1
grep -q 'shop.pyite.lab' /etc/hosts || printf '192.168.10.10 shop.pyite.lab\n192.168.3.10 ca.pyite.lab\n' >> /etc/hosts
# alice's enrolment password for the lab CA's "staff" provisioner (a lab test credential; lab 3)
install -d -m 700 /etc/pyite /root/alice
printf 'lab-staff-enrol-only\n' > /etc/pyite/staff.pass; chmod 600 /etc/pyite/staff.pass
# shop-login: log in to the shop as jim, one of Juice Shop's seeded test customers (his password is in Juice Shop's
# data/static/users.yml), and print the session token the shop returns. Juice Shop answers a login with JSON;
# its web page then keeps the token in a cookie named "token".
cat > /usr/local/bin/shop-login <<'SH'
#!/bin/sh
curl -sS -m 10 https://shop.pyite.lab/rest/user/login -H 'Content-Type: application/json' \
  -d '{"email":"jim@juice-sh.op","password":"ncc-1701"}' |
  python3 -c 'import sys, json; print(json.load(sys.stdin)["authentication"]["token"])'
SH
chmod 755 /usr/local/bin/shop-login
# lab plumbing, at start-up only: trust the lab root CA, as a browser trusts a public one it ships with
setsid sh -c 'for i in $(seq 120); do
  curl -sfk -m 3 https://ca.pyite.lab/roots.pem -o /etc/pyite/root.crt.new && grep -q BEGIN /etc/pyite/root.crt.new && break; sleep 1
done; mv /etc/pyite/root.crt.new /etc/pyite/root.crt
cp /etc/pyite/root.crt /usr/local/share/ca-certificates/pyite-lab-root.crt; update-ca-certificates >/dev/null 2>&1' </dev/null >/dev/null 2>&1 &
