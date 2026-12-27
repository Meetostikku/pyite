# ca: the lab's certificate authority, ca.pyite.lab, run by step-ca (Smallstep). It stands in for a public CA:
# a new root and intermediate are made at every lab start, and nothing here ever leaves the lab.
#   eth1 192.168.3.10/24, gateway fw1
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.3.10/24 dev eth1
ip route add default via 192.168.3.1
# the lab's public names (the lab runs no DNS server; cyber-dns-email teaches one)
grep -q 'shop.pyite.lab' /etc/hosts || printf '192.168.10.10 shop.pyite.lab\n192.168.3.10 ca.pyite.lab\n' >> /etc/hosts

# Lab test credentials, never real ones: the CA keys' password and the two provisioners' passwords.
install -d -m 700 /etc/pyite
printf 'lab-ca-keys-only\n' > /etc/pyite/ca.pass
printf 'lab-ops-enrol-only\n' > /etc/pyite/ops.pass
printf 'lab-staff-enrol-only\n' > /etc/pyite/staff.pass
chmod 600 /etc/pyite/*.pass
export STEPPATH=/root/.step
if [ ! -f $STEPPATH/config/ca.json ]; then
  # a root CA and an intermediate CA, both EC P-256; the JWK provisioner "ops" signs certificates for servers
  step ca init --name "PYITE Lab" --dns ca.pyite.lab --address :443 --deployment-type standalone \
    --provisioner ops --password-file /etc/pyite/ca.pass --provisioner-password-file /etc/pyite/ops.pass >/dev/null 2>&1
  step ca provisioner update ops --x509-default-dur 2160h --x509-max-dur 2160h >/dev/null 2>&1
  # "staff" signs certificates for people (client certificates), 30 days
  step ca provisioner add staff --type JWK --create --password-file /etc/pyite/staff.pass \
    --x509-default-dur 720h --x509-max-dur 720h >/dev/null 2>&1
fi
setsid sh -c 'step-ca --password-file /etc/pyite/ca.pass /root/.step/config/ca.json >> /var/log/step-ca.log 2>&1' </dev/null >/dev/null 2>&1 &
