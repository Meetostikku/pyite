# ns1: the site's name server (dnsmasq), on its own network behind r1.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ns1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tns1.lab.example ns1\n' > /etc/hosts
printf 'nameserver 127.0.0.1\nsearch lab.example\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
cat > /etc/dnsmasq.d/lab.conf <<'CONF'
no-resolv
no-hosts
domain-needed
bind-interfaces
interface=eth1
interface=lo
local=/lab.example/
domain=lab.example
host-record=ns1.lab.example,192.168.2.10
host-record=srv1.lab.example,192.168.1.10
host-record=ws1.lab.example,192.168.5.20
host-record=intranet.lab.example,192.168.2.10
CONF
printf 'intranet on ns1\n' > /var/www/html/index.html
systemctl enable --now dnsmasq.service nginx.service 2>/dev/null
