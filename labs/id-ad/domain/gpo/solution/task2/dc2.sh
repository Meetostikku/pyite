# the logon rights in the GPO's security template, the version raised in GPT.INI and in the directory
export KRB5CCNAME=FILE:/tmp/admin-gpo2
echo Harbor-Admin-2026 | kinit administrator >/dev/null
G=$(samba-tool gpo listall 2>/dev/null | awk '/^GPO/ {g=$3} /^display name *: Harbor Servers Logon$/ {print g}')
D=/var/lib/samba/sysvol/ad.harbor.test/Policies/$G
SID=$(wbinfo --name-to-sid='HARBOR\staff' | cut -d' ' -f1)
mkdir -p "$D/Machine/Microsoft/Windows NT/SecEdit"
printf '[Unicode]\r\nUnicode=yes\r\n[Version]\r\nsignature="$CHICAGO$"\r\nRevision=1\r\n[Privilege Rights]\r\nSeInteractiveLogonRight = *%s\r\nSeRemoteInteractiveLogonRight = *%s\r\n' "$SID" "$SID" > "$D/Machine/Microsoft/Windows NT/SecEdit/GptTmpl.inf"
printf '[General]\r\nVersion=1\r\n' > "$D/GPT.INI"
printf 'dn: CN=%s,CN=Policies,CN=System,DC=ad,DC=harbor,DC=test\nchangetype: modify\nreplace: gPCMachineExtensionNames\ngPCMachineExtensionNames: [{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]\n-\nreplace: versionNumber\nversionNumber: 1\n' "$G" > /tmp/gpo-version.ldif
ldbmodify -H ldap://dc2.ad.harbor.test --use-kerberos=required /tmp/gpo-version.ldif </dev/null >/dev/null
samba-tool ntacl sysvolreset </dev/null >/dev/null 2>&1
# the GPO object is in the directory: dc1 pulls the domain partition from dc2 now
for i in $(seq 4); do
  timeout 15 samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test DC=ad,DC=harbor,DC=test --use-kerberos=required </dev/null > /root/gpo-repl.log 2>&1 && break
  sleep 5
done
kdestroy
# SYSVOL is not replicated by Samba: dc1 pulls dc2's copy, as in ad-domain-operations, Part 5
ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@dc1.ad.harbor.test 'rsync -XAaz --delete-after root@dc2.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/ </dev/null && samba-tool ntacl sysvolreset >/dev/null 2>&1'
