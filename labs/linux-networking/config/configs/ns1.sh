# ns1: the site's name server (dnsmasq) and time server (chrony), on its own network behind r1.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ns1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tns1.lab.example ns1\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 127.0.0.1\nsearch lab.example\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip addr add 2001:db8:2::10/64 dev eth1 nodad
ip route replace default via 192.168.2.1
ip -6 route replace default via 2001:db8:2::1
# DNS: the zone lab.example, answered from these records only (no forwarding, the lab has no Internet)
cat > /etc/dnsmasq.d/lab.conf <<'CONF'
no-resolv
no-hosts
domain-needed
bind-interfaces
interface=eth1
interface=lo
local=/lab.example/
domain=lab.example
host-record=ns1.lab.example,192.168.2.10,2001:db8:2::10
host-record=srv1.lab.example,192.168.1.10,2001:db8:1::10
host-record=r1.lab.example,192.168.1.1,2001:db8:1::1
host-record=intranet.lab.example,192.168.2.10
txt-record=lab.example,"answered by ns1"
CONF
# time: ns1 has no upstream in the lab, so it serves its own clock (chrony.conf(5), "local"). Its stratum is
# picked at each start, 4 to 11, so the stratum srv1 reports in hostnet-config-time Task 2 is the learner's own.
[ -s /etc/chrony/lab-stratum ] || echo $(( $(od -An -N1 -tu1 /dev/urandom) % 8 + 4 )) > /etc/chrony/lab-stratum
cat > /etc/chrony/chrony.conf <<CONF
# ns1: the lab's time server. chronyd runs with -x (see /etc/default/chrony): it never steers the clock.
local stratum $(cat /etc/chrony/lab-stratum)
allow 192.168.0.0/16
allow 2001:db8::/32
driftfile /var/lib/chrony/chrony.drift
CONF
# a small intranet page, for names to point at
printf 'intranet on ns1\n' > /var/www/html/index.html
systemctl enable --now dnsmasq.service chrony.service nginx.service 2>/dev/null
