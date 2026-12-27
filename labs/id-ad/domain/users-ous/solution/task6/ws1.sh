# three wrong passwords lock grace out (contractors-pso: threshold 3); the try with her real password is then refused
A='-H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026'
if ! samba-tool user show grace $A --attributes=lockoutTime 2>/dev/null | grep -q '^lockoutTime:'; then
  for i in 1 2 3; do echo Not-Her-Password | KRB5CCNAME=FILE:/tmp/t6-grace kinit grace >/dev/null 2>&1; done
  echo Grace-2026 | KRB5CCNAME=FILE:/tmp/t6-grace kinit grace >/dev/null 2>&1
fi
samba-tool user unlock grace $A >/dev/null
samba-tool user disable grace $A >/dev/null
