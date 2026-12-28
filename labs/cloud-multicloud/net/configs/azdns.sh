#!/bin/bash
# azdns: Azure's DNS for vnet-hub, BUILT BY HAND (there is no Azure API in this lab). One Unbound plays:
# - 168.63.129.16, the address where Azure answers the DNS queries of every VM in a virtual network that uses
#   Azure-provided DNS (azvm asks it; azgw routes it here), with the private DNS zone azure.kestrel.internal linked
#   to vnet-hub (/etc/unbound/zones/azure.kestrel.internal.conf);
# - the DNS private resolver dnspr-hub, whose endpoints you build in cloud-multicloud-net-cloud-dns: its outbound
#   endpoint takes 10.30.2.4 in the subnet dns-outbound (10.30.2.0/24), its inbound endpoint 10.30.3.4 in the subnet
#   dns-inbound (10.30.3.0/24). Its files go in /etc/unbound/dnspr-hub/ (empty at the start).
# azdns-apply checks the files and restarts Unbound, the lab's stand-in for saving the resource in the portal.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.2.4/24 dev eth1
ip addr replace 168.63.129.16/32 dev lo
ip route replace default via 10.30.2.1 dev eth1
mkdir -p /etc/unbound/zones /etc/unbound/dnspr-hub
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  # Azure DNS for vnet-hub: answers azvm and the rest of the virtual network at 168.63.129.16
  interface: 168.63.129.16
  access-control: 10.30.0.0/16 allow
  ip-freebind: yes
  module-config: "iterator"
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  verbosity: 1
  log-queries: yes
  log-replies: yes
  log-servfail: yes
  # this lab's values: forget an answer or a failure quickly, so a fix shows within seconds
  cache-max-ttl: 30
  cache-max-negative-ttl: 10
  infra-host-ttl: 30
  infra-keep-probing: yes
include: /etc/unbound/zones/*.conf
include: /etc/unbound/dnspr-hub/*.conf
CONF
cat > /etc/unbound/zones/azure.kestrel.internal.conf <<'CONF'
# private DNS zone azure.kestrel.internal, with a virtual network link to vnet-hub: Azure DNS answers it for the
# VMs of vnet-hub (and for what reaches the resolver's inbound endpoint)
server:
  local-zone: "azure.kestrel.internal." static
  local-data: "azvm.azure.kestrel.internal. 60 IN A 10.30.1.10"
CONF
cat > /usr/local/bin/azdns-apply <<'SH'
#!/bin/sh
# azdns-apply: check Unbound's files, then restart it with them (prints the error and keeps the old one otherwise)
unbound-checkconf /etc/unbound/unbound.conf || exit 1
pkill -x unbound 2>/dev/null; for i in $(seq 50); do pgrep -x unbound >/dev/null || break; sleep 0.2; done
unbound -c /etc/unbound/unbound.conf && echo "azdns: Unbound restarted with $(ls /etc/unbound/dnspr-hub | wc -l) resolver file(s)"
SH
chmod 755 /usr/local/bin/azdns-apply
azdns-apply >/dev/null
