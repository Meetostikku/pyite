# Part 5: the wiki's steps after a DC join (Samba wiki, Joining a Samba DC to an Existing Active Directory)
# 1. dc1's ID map: a copy taken under a read lock on dc1, put in place while dc2's Samba is stopped
ssh -n -o BatchMode=yes root@dc1.ad.harbor.test "python3 -c 'import shutil, tdb; db = tdb.Tdb(\"/var/lib/samba/private/idmap.ldb\"); db.read_lock_all(); shutil.copyfile(\"/var/lib/samba/private/idmap.ldb\", \"/root/idmap.ldb.copy\"); db.read_unlock_all()'"
systemctl stop samba-ad-dc
scp -q -o BatchMode=yes root@dc1.ad.harbor.test:/root/idmap.ldb.copy /var/lib/samba/private/idmap.ldb </dev/null
# 2. SYSVOL from dc1, the PDC emulator, with its extended attributes and ACLs
rsync -XAaz --delete-after root@dc1.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/ </dev/null
systemctl start samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
net cache flush
samba-tool ntacl sysvolreset
# 3. dc2 asks its own DNS server first, then dc1
printf 'nameserver 10.40.0.12\nnameserver 10.40.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
