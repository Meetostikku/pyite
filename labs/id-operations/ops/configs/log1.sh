# log1: the office's log server (rsyslog). It starts empty: lab iam-ops-audit makes it receive the office's logs.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'log1\n' > /etc/hostname; hostname log1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.50\tlog1.ad.harbor.test log1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.50/24 dev eth1
systemctl enable --now rsyslog >/dev/null 2>&1
# log1's own certificate for syslog over TLS (lab iam-ops-audit, Part 7), from a lab CA made here at start
# (pyite-lab-ca: no key is in the image); the CA's certificate is published at http://log1/ca.crt
pyite-lab-ca init "Harbor log CA"; pyite-lab-ca issue log1.ad.harbor.test log1; pyite-lab-ca publish /var/www/html
systemctl enable --now nginx >/dev/null 2>&1
true
