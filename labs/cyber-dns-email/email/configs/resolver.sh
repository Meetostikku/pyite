# resolver: the validating resolver every lab host uses (Unbound 1.20). It asks ns1 for the lab's
# domains and trusts the keys of pyite.lab and partner.lab, read from ns1 at boot (standing in for the
# chain from the root that dnsmail-dnssec-chain builds).
ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route add default via 192.168.2.1
printf 'nameserver 127.0.0.1\n' > /etc/resolv.conf
: > /etc/unbound/lab-anchors
for z in pyite.lab partner.lab; do
  for i in $(seq 1 30); do
    k=$(timeout 3 dig +short +norec @192.168.1.10 DNSKEY $z | grep '^257 ')
    [ -n "$k" ] && break; sleep 1
  done
  echo "$z. 3600 IN DNSKEY $k" >> /etc/unbound/lab-anchors
done
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 0.0.0.0
  access-control: 192.168.0.0/16 allow
  access-control: 198.51.100.0/24 allow
  access-control: 127.0.0.0/8 allow
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  verbosity: 1
  log-queries: yes
  # validate: SERVFAIL for data that fails its signatures, the AD bit for data that checks out
  module-config: "validator iterator"
  trust-anchor-file: /etc/unbound/lab-anchors
  val-log-level: 2
  # the attacker's domain is not signed; don't look for a chain above it
  domain-insecure: "example"
  # keep answers short-lived, so records you add in the labs show up within seconds
  cache-max-ttl: 20
  cache-max-negative-ttl: 5
  qname-minimisation: no
stub-zone:
  name: "pyite.lab"
  stub-addr: 192.168.1.10
stub-zone:
  name: "partner.lab"
  stub-addr: 192.168.1.10
stub-zone:
  name: "pyite-lab.example"
  stub-addr: 192.168.1.10
CONF
unbound -c /etc/unbound/unbound.conf
