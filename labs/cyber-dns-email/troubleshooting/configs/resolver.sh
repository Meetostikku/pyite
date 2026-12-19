# resolver: the validating recursive resolver (Unbound 1.20) that pyite.lab's customers and the lab's
# mail servers use. It asks ns1 for the lab's domains and trusts pyite.lab's key (its trust anchor, read
# from ns1 at boot, standing in for the chain from the root that dnsmail-dnssec-chain builds).
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.53/24 dev eth1
printf 'nameserver 127.0.0.1\n' > /etc/resolv.conf
for i in $(seq 1 60); do
  k=$(timeout 3 dig +short +norec DNSKEY pyite.lab @10.0.0.4 | grep '^257 ')
  [ -n "$k" ] && break; sleep 1
done
echo "pyite.lab. 3600 IN DNSKEY $k" > /etc/unbound/lab.anchor
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 0.0.0.0
  access-control: 10.0.0.0/24 allow
  access-control: 127.0.0.0/8 allow
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  log-time-ascii: yes
  verbosity: 1
  qname-minimisation: no
  # validate from pyite.lab's key: AD for data that checks out, SERVFAIL for data that fails
  module-config: "validator iterator"
  trust-anchor-file: /etc/unbound/lab.anchor
  val-log-level: 2
  # lab timers: keep answers 20 s at most, and remember a failure 5 s, so every change shows soon
  cache-max-ttl: 20
  cache-max-negative-ttl: 5
  val-bogus-ttl: 5
  local-zone: "10.in-addr.arpa." nodefault
stub-zone:
  name: "pyite.lab"
  stub-addr: 10.0.0.4
stub-zone:
  name: "partner.lab"
  stub-addr: 10.0.0.4
stub-zone:
  name: "mailcloud.lab"
  stub-addr: 10.0.0.4
stub-zone:
  name: "helpdesk.lab"
  stub-addr: 10.0.0.4
remote-control:
  control-enable: yes
  control-interface: /run/unbound.ctl
CONF
unbound -c /etc/unbound/unbound.conf
