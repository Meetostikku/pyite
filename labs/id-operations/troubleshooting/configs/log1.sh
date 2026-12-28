# log1: the office's log server (rsyslog): the office's logs, one file per host in /var/log/office/
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'log1\n' > /etc/hostname; hostname log1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.50\tlog1.ad.harbor.test log1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.50/24 dev eth1
cat > /etc/rsyslog.d/10-office.conf <<'CONF'
# the office's logs, from the network: UDP and TCP port 514 (RFC 5426, RFC 6587)
module(load="imudp")
input(type="imudp" port="514")
module(load="imtcp")
input(type="imtcp" port="514")
# one file per sending host, by the name in each message
template(name="office-per-host" type="string" string="/var/log/office/%HOSTNAME%.log")
if $fromhost-ip != "127.0.0.1" then {
  action(type="omfile" dynaFile="office-per-host")
  stop
}
CONF
mkdir -p /var/log/office
systemctl enable rsyslog >/dev/null 2>&1; systemctl restart rsyslog
true
