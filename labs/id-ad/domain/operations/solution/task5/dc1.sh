# dc1 is built again: a fresh join under its old name, then what Part 5 of ad-domain-second-dc did for dc2
S=CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
w() { ldbsearch -H /var/lib/samba/private/sam.ldb -b "CN=NTDS Settings,CN=$1,$S" -s base whenCreated 2>/dev/null | sed -n 's/^whenCreated: //p'; }
w1=$(w DC1); w2=$(w DC2)
if [ -z "$w1" ] || [ -z "$w2" ] || ! [ "$w1" \> "$w2" ]; then
  systemctl stop samba-ad-dc; systemctl disable samba-ad-dc >/dev/null 2>&1
  rm -f /etc/samba/smb.conf
  rm -rf /var/lib/samba/private/* /var/lib/samba/sysvol/* /var/cache/samba/*
  find /var/lib/samba -maxdepth 1 \( -name '*.tdb' -o -name '*.ldb' \) -delete
  printf 'nameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
  # NTLM is off on dc2 (ad-domain-secure-defaults): the join signs in with a Kerberos ticket
  export KRB5CCNAME=FILE:/tmp/admin-join
  echo Harbor-Admin-2026 | kinit administrator@AD.HARBOR.TEST >/dev/null
  samba-tool domain join ad.harbor.test DC --use-kerberos=required --dns-backend=SAMBA_INTERNAL \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' --option='idmap_ldb:use rfc2307 = yes'
  kdestroy
  unset KRB5CCNAME
  cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
  # the office's settings from ad-domain-dns and ad-domain-secure-defaults: the join wrote a new smb.conf
  sed -i '/^[[:space:]]*dns forwarder[[:space:]]*=/d' /etc/samba/smb.conf
  sed -i '/^\[global\]/a \	dns forwarder = 10.40.0.2\n\tkdc supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96\n\tkdc default domain supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96\n\tntlm auth = disabled\n\tlog level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log' /etc/samba/smb.conf
  # dc2's ID map and SYSVOL: dc2 is the PDC emulator now
  ssh -n -o BatchMode=yes root@dc2.ad.harbor.test "python3 -c 'import shutil, tdb; db = tdb.Tdb(\"/var/lib/samba/private/idmap.ldb\"); db.read_lock_all(); shutil.copyfile(\"/var/lib/samba/private/idmap.ldb\", \"/root/idmap.ldb.copy\"); db.read_unlock_all()'"
  scp -q -o BatchMode=yes root@dc2.ad.harbor.test:/root/idmap.ldb.copy /var/lib/samba/private/idmap.ldb </dev/null
  rsync -XAaz --delete-after root@dc2.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/ </dev/null
  systemctl unmask samba-ad-dc >/dev/null 2>&1
  systemctl enable --now samba-ad-dc >/dev/null 2>&1
  for i in $(seq 90); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
  net cache flush
samba-tool ntacl sysvolreset
  printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
fi
# the DC's own DNS records, its site's SRV records among them: samba_dnsupdate adds what is missing (#1940)
for i in $(seq 30); do
  samba_dnsupdate --verbose > /root/dnsupdate-$i.log 2>&1 </dev/null
  host -t SRV _ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test 10.40.0.11 2>/dev/null | grep -q 'dc1.ad.harbor.test' && break
  sleep 5
done
for i in $(seq 60); do samba-tool drs showrepl --summary 2>/dev/null | grep -q "ALL GOOD" && break; sleep 3; done
