# alice's first login on srv1 makes her home folder (pam_mkhomedir)
export KRB5CCNAME=FILE:/tmp/t5-alice
echo Alice-2026 | kinit alice >/dev/null 2>&1
ssh -n -o GSSAPIAuthentication=yes -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
  alice@ad.harbor.test@srv1.ad.harbor.test true
kdestroy 2>/dev/null; true
