# dc1: the office's domain controller (as the iam-ops series left it: audit on, sent to log1), Samba AD (domain ad.harbor.test, realm AD.HARBOR.TEST), built at lab start
# as the id-ad module left one: OUs, the four people and their groups, and the service accounts the other
# systems bind with. It also answers DNS for the domain, so every node finds the others by name.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DC's zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'dc1\n' > /etc/hostname; hostname dc1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.11\tdc1.ad.harbor.test dc1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.11/24 dev eth1
# dc1's LDAPS certificate (#1944), from a lab CA made here at start (pyite-lab-ca: no key is in the image). Its CA
# certificate is published at http://dc1/ca.crt at once, before the domain is built: Keycloak on idp reads the
# CA only when it starts and waits for it at most 3 minutes, and building the domain takes longer on a slow
# computer. Samba uses these files (its tls keyfile, certfile and cafile under private/tls) instead of making its own.
pyite-lab-ca init "Harbor domain CA"
[ -f /etc/pyite/ca/dc1.ad.harbor.test.crt ] || pyite-lab-ca issue dc1.ad.harbor.test dc1
pyite-lab-ca publish /var/www/html
systemctl enable --now nginx >/dev/null 2>&1
if [ ! -e /var/lib/samba/private/sam.ldb ]; then
  rm -f /etc/samba/smb.conf
  samba-tool domain provision --realm=AD.HARBOR.TEST --domain=HARBOR --server-role=dc --dns-backend=SAMBA_INTERNAL \
    --use-rfc2307 --host-ip=10.60.0.11 --adminpass='Harbor-Admin-2026' \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' >/dev/null
fi
# no DNS forwarder: the office LAN has no outside name server, and provision wrote dc1 itself as the forwarder
# (from resolv.conf), which would send every name outside the zone round in a loop
sed -i '/^[[:space:]]*dns forwarder[[:space:]]*=/d' /etc/samba/smb.conf
grep -q auth_audit /etc/samba/smb.conf || { sed -i '/^\[global\]/a\	logging = syslog@3 file' /etc/samba/smb.conf; sed -i '/^\[global\]/a\	log level = 1 auth_audit:3' /etc/samba/smb.conf; }
echo '*.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable --now rsyslog >/dev/null 2>&1
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
install -d -m 700 /var/lib/samba/private/tls
install -m 600 /etc/pyite/ca/dc1.ad.harbor.test.key /var/lib/samba/private/tls/key.pem
install -m 644 /etc/pyite/ca/dc1.ad.harbor.test.crt /var/lib/samba/private/tls/cert.pem
install -m 644 /etc/pyite/ca/ca.crt /var/lib/samba/private/tls/ca.pem
systemctl unmask samba-ad-dc >/dev/null 2>&1
systemctl enable --now samba-ad-dc >/dev/null 2>&1
for i in $(seq 150); do samba-tool domain info 10.60.0.11 >/dev/null 2>&1 && host -t SRV _ldap._tcp.ad.harbor.test 10.60.0.11 >/dev/null 2>&1 && break; sleep 2; done
samba-tool domain passwordsettings set --max-pwd-age=0 >/dev/null 2>&1
# the office's names in the domain's zone (the servers that don't join the domain have no other way in)
for h in idp:10 app1:21 srv1:22 ws1:31 radius1:41 tacacs1:42 log1:50 r1:1; do
  samba-tool dns query 127.0.0.1 ad.harbor.test ${h%%:*} A -U administrator%Harbor-Admin-2026 >/dev/null 2>&1 ||
    samba-tool dns add 127.0.0.1 ad.harbor.test ${h%%:*} A 10.60.0.${h#*:} -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
done
# people (OU=Staff) and their groups, as in the id-ad module
for o in Staff Services Servers; do samba-tool ou list | grep -qx OU=$o || samba-tool ou add OU=$o >/dev/null; done
for g in staff ops helpdesk contractors; do samba-tool group show $g >/dev/null 2>&1 || samba-tool group add $g --groupou=OU=Staff >/dev/null; done
for u in alice:Alice bob:Bob carol:Carol dave:Dave; do
  n=${u%%:*}; g=${u#*:}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n $g-2026 --userou=OU=Staff --given-name=$g --surname=Harbor --mail-address=$n@harbor.test >/dev/null
done
for p in staff:alice staff:bob staff:carol ops:bob helpdesk:carol contractors:dave; do
  samba-tool group listmembers ${p%%:*} | grep -qx ${p#*:} || samba-tool group addmembers ${p%%:*} ${p#*:} >/dev/null
done
# lab plumbing: this lab's starting state
samba-tool user show dharbor >/dev/null 2>&1 || samba-tool user create dharbor Dharbor-2025 --userou=OU=Staff --given-name=Dave --surname=Harbor-Ext --mail-address=dharbor@harbor.test >/dev/null
samba-tool group show proj-datamove >/dev/null 2>&1 || samba-tool group add proj-datamove --groupou=OU=Staff --description="data move project" >/dev/null
samba-tool group listmembers proj-datamove | grep -qx dharbor || samba-tool group addmembers proj-datamove dharbor >/dev/null
samba-tool group listmembers ops | grep -qx proj-datamove || samba-tool group addmembers ops proj-datamove >/dev/null
# the service accounts other systems bind with (OU=Services)
for s in svc-keycloak:Svc-Keycloak-2026 svc-radius:Svc-Radius-2026 svc-tacacs:Svc-Tacacs-2026; do
  n=${s%%:*}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n ${s#*:} --userou=OU=Services --description="service account" >/dev/null
  samba-tool user setexpiry $n --noexpiry >/dev/null 2>&1
done
true
