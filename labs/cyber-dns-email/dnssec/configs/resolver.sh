# resolver: the site's recursive resolver (Unbound), and the site's gateway: eth1 to the site LAN, eth2 to
# the provider's router. It validates, but has no trust anchor yet, so every answer is "insecure".
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv4.ip_forward=1
for i in eth1 eth2; do ip link set $i mtu 1500; done
ip addr add 192.168.1.53/24 dev eth1
ip addr add 10.0.1.53/24 dev eth2
ip route add default via 10.0.1.1
cat > /etc/unbound/root.hints <<'HINTS'
.            3600000  NS  a.root.lab.
a.root.lab.  3600000  A   10.0.0.2
HINTS
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 192.168.1.53
  interface: 127.0.0.1
  access-control: 192.168.1.0/24 allow
  access-control: 127.0.0.0/8 allow
  root-hints: /etc/unbound/root.hints
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  log-time-ascii: yes
  verbosity: 1
  qname-minimisation: no
  # the validator runs, but there is no trust anchor yet: nothing can be proved, so nothing is "secure"
  module-config: "validator iterator"
  # lab timers: keep answers 10 s at most, and remember a failure 5 s, so every change shows at once
  cache-max-ttl: 10
  cache-max-negative-ttl: 10
  val-bogus-ttl: 5
  # the lab's addresses are private 10.x ones: let lookups for them through
  local-zone: "10.in-addr.arpa." nodefault
  # the DNSSEC settings the labs change, one small file each
  include: "/etc/unbound/local.d/*.conf"
remote-control:
  control-enable: yes
  control-interface: /run/unbound.ctl
CONF
mkdir -p /etc/unbound/local.d
cat > /etc/unbound/local.d/validation.conf <<'CONF'
  # a cautious first step: validate, but hand out answers that fail anyway (dnsmail-dnssec-bogus)
  val-permissive-mode: yes
CONF
unbound -c /etc/unbound/unbound.conf
