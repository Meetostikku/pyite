# dc1: the office's domain controller, Samba AD (domain ad.harbor.test, realm AD.HARBOR.TEST), built at lab start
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
# people (OU=Staff) and their groups, as in the id-ad module; netadmins may change the router r1
for o in Staff Services Servers; do samba-tool ou list | grep -qx OU=$o || samba-tool ou add OU=$o >/dev/null; done
for g in staff ops helpdesk contractors netadmins; do samba-tool group show $g >/dev/null 2>&1 || samba-tool group add $g --groupou=OU=Staff >/dev/null; done
for u in alice:Alice bob:Bob carol:Carol dave:Dave; do
  n=${u%%:*}; g=${u#*:}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n $g-2026 --userou=OU=Staff --given-name=$g --surname=Harbor --mail-address=$n@harbor.test >/dev/null
done
for p in staff:alice staff:bob staff:carol ops:bob helpdesk:carol contractors:dave netadmins:bob; do
  samba-tool group listmembers ${p%%:*} | grep -qx ${p#*:} || samba-tool group addmembers ${p%%:*} ${p#*:} >/dev/null
done
# the service accounts other systems bind with (OU=Services), as the office set them up years ago: Keycloak's
# was put in Domain Admins "to make it work"
for s in svc-keycloak:Svc-Keycloak-2026 svc-radius:Svc-Radius-2026 svc-tacacs:Svc-Tacacs-2026; do
  n=${s%%:*}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n ${s#*:} --userou=OU=Services --description="service account" >/dev/null
  samba-tool user setexpiry $n --noexpiry >/dev/null 2>&1
done
samba-tool group listmembers "Domain Admins" | grep -qx svc-keycloak || samba-tool group addmembers "Domain Admins" svc-keycloak >/dev/null
# lab plumbing: what years of running an office leave behind, for labs iam-ops-service-accounts and
# iam-ops-review. Names are drawn at random once per lab start and kept in /var/lib/pyite-office, so a
# workbook can't give the answers. Every person's lab password is <Name>-2026 (Gwen-2026).
S=/var/lib/pyite-office; mkdir -p $S
pick() { [ -s $S/$1 ] || shuf -n1 -e $2 > $S/$1; cat $S/$1; }
cap() { printf '%s%s' "$(printf '%s' "${1:0:1}" | tr a-z A-Z)" "${1:1}"; }
lo=$(pick leftover "svc-backup svc-scanner svc-wiki svc-print")
nm=$(pick nested "gwen ivy jon")
dm=$(pick dormant "hank kim leo")
# a program's account someone made in OU=Staff, outside the office's convention, for a tool long gone
samba-tool user show $lo >/dev/null 2>&1 || samba-tool user create $lo "$(head -c 18 /dev/urandom | base64)-9a" --userou=OU=Staff --description="service account" >/dev/null
samba-tool user setexpiry $lo --noexpiry >/dev/null 2>&1
# a project group, from an old network project, that was put inside netadmins and never taken out
samba-tool group show projects-2024 >/dev/null 2>&1 || samba-tool group add projects-2024 --groupou=OU=Staff --description="network refresh project 2024" >/dev/null
samba-tool user show $nm >/dev/null 2>&1 || samba-tool user create $nm "$(cap $nm)-2026" --userou=OU=Staff --given-name="$(cap $nm)" --surname=Harbor --mail-address=$nm@harbor.test >/dev/null
for p in staff:$nm projects-2024:$nm netadmins:projects-2024; do
  samba-tool group listmembers ${p%%:*} | grep -qx ${p#*:} || samba-tool group addmembers ${p%%:*} ${p#*:} >/dev/null
done
# an administrator from before, who moved to another job and hasn't signed in since: still in Domain Admins
samba-tool user show $dm >/dev/null 2>&1 || samba-tool user create $dm "$(cap $dm)-2026" --userou=OU=Staff --given-name="$(cap $dm)" --surname=Harbor --mail-address=$dm@harbor.test >/dev/null
samba-tool user setexpiry $dm --noexpiry >/dev/null 2>&1
samba-tool group listmembers "Domain Admins" | grep -qx $dm || samba-tool group addmembers "Domain Admins" $dm >/dev/null
# his last sign-in, 200 days ago, as the domain recorded it (lastLogonTimestamp, in 100 ns units since 1601)
if ! samba-tool user show $dm --attributes=lastLogonTimestamp 2>/dev/null | grep -q '^lastLogonTimestamp'; then
  t=$(( ($(date +%s) - 200*86400 + 11644473600) * 10000000 ))
  printf 'dn: %s\nchangetype: modify\nreplace: lastLogonTimestamp\nlastLogonTimestamp: %s\n' \
    "$(samba-tool user show $dm --attributes=dn | sed -n 's/^dn: //p')" "$t" | ldbmodify -H /var/lib/samba/private/sam.ldb >/dev/null 2>&1
fi
# two more people of the office (their lab passwords are Mia-2026 and Noah-2026)
for n in mia:Mia noah:Noah; do
  samba-tool user show ${n%%:*} >/dev/null 2>&1 || samba-tool user create ${n%%:*} ${n#*:}-2026 --userou=OU=Staff --given-name=${n#*:} --surname=Harbor --mail-address=${n%%:*}@harbor.test >/dev/null
  samba-tool group listmembers staff | grep -qx ${n%%:*} || samba-tool group addmembers staff ${n%%:*} >/dev/null
done
# today's changes from human resources (HR), for lab iam-ops-joiner-mover: a new hire, a contractor whose
# contract ends on a date drawn at random, and a mover
mkdir -p /root/hr
[ -s /root/hr/today.csv ] || {
  n=$(shuf -i 30-120 -n1)
  printf '# Harbor HR: changes for %s\naction,user,given,surname,role,ends\njoin,erin,Erin,Harbor,helpdesk,\njoin,frank,Frank,Harbor,contractor,%s\nmove,carol,Carol,Harbor,ops,\n' \
    "$(date -u +%F)" "$(date -u -d "+$n days" +%F)" > /root/hr/today.csv; }
true
