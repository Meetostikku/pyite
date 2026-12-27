# dc1: the first domain controller. The domain ad.harbor.test, built at lab start as the ad-domain series leaves it.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'dc1\n' > /etc/hostname; hostname dc1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.11\tdc1.ad.harbor.test dc1\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.11/24 dev eth1
# a DC is its own name server: once the domain exists, dc1 answers for ad.harbor.test (Samba wiki, Setting up Samba as an AD DC)
# the domain, as labs ad-domain-provision and ad-domain-users-ous made it
if [ ! -e /var/lib/samba/private/sam.ldb ]; then
  rm -f /etc/samba/smb.conf
  samba-tool domain provision --realm=AD.HARBOR.TEST --domain=HARBOR --server-role=dc --dns-backend=SAMBA_INTERNAL \
    --use-rfc2307 --host-ip=10.40.0.11 --adminpass='Harbor-Admin-2026' \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' >/dev/null
fi
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc >/dev/null 2>&1
systemctl enable --now samba-ad-dc >/dev/null 2>&1
for i in $(seq 90); do (echo > /dev/tcp/10.40.0.11/389) 2>/dev/null && samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
sed -i 's/^\([[:space:]]*dns forwarder[[:space:]]*=\).*/\1 10.40.0.2/' /etc/samba/smb.conf; systemctl restart samba-ad-dc
for i in $(seq 150); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && host -t SRV _ldap._tcp.ad.harbor.test 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
samba-tool ou list | grep -qx OU=Staff || samba-tool ou add OU=Staff >/dev/null
samba-tool ou list | grep -qx OU=Servers || samba-tool ou add OU=Servers >/dev/null
for g in staff ops helpdesk contractors; do samba-tool group show $g >/dev/null 2>&1 || samba-tool group add $g --groupou=OU=Staff >/dev/null; done
for u in alice:Alice bob:Bob carol:Carol dave:Dave; do
  n=${u%%:*}; g=${u#*:}
  samba-tool user show $n >/dev/null 2>&1 || samba-tool user create $n $g-2026 --userou=OU=Staff --given-name=$g --surname=Harbor >/dev/null
done
for p in staff:alice staff:bob staff:carol ops:bob helpdesk:carol contractors:dave; do
  samba-tool group listmembers ${p%%:*} | grep -qx ${p#*:} || samba-tool group addmembers ${p%%:*} ${p#*:} >/dev/null
done
samba-tool dns add 127.0.0.1 ad.harbor.test srv1 A 10.40.0.21 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
samba-tool dns add 127.0.0.1 ad.harbor.test srv2 A 10.40.0.23 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
samba-tool dns add 127.0.0.1 ad.harbor.test srv3 A 10.40.0.24 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
# the office's account policy
samba-tool domain passwordsettings set --account-lockout-threshold=5 --account-lockout-duration=1440 --reset-account-lockout-after=30 >/dev/null 2>&1
# wait for dc2 to join, then the office's settings and a new hire
(
for i in $(seq 200); do samba-tool drs showrepl 2>/dev/null | grep -q "DC2 via RPC" && break; sleep 3; done
sleep 10
samba-tool drs options dc1.ad.harbor.test --dsa-option=+DISABLE_OUTBOUND_REPL -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
samba-tool user show frank >/dev/null 2>&1 || samba-tool user create frank Frank-2026 --userou=OU=Staff --given-name=Frank --surname=Harbor >/dev/null
) >/dev/null 2>&1 </dev/null &
