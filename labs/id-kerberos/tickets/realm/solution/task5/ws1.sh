# the policy, through kadmind as alice/admin (the workbook uses kadmin.local on kdc1; both reach the same database)
A='kadmin -p alice/admin -w Admin-2026 -q'
$A "getpol people" 2>/dev/null | grep -q '^Policy: people' || \
  $A "addpol -minlength 12 -minclasses 3 -history 3 -maxfailure 3 -failurecountinterval 10m -lockoutduration 10m people" >/dev/null 2>&1
$A "modprinc -policy people alice" >/dev/null 2>&1
$A "modprinc -policy people bob" >/dev/null 2>&1
# bob changes his own password with kpasswd, unless an earlier run already did
if ! echo Harbor-Bob-2027 | KRB5CCNAME=FILE:/tmp/sol-bob kinit bob >/dev/null 2>&1; then
  printf 'Bob-2026\nHarbor-Bob-2027\nHarbor-Bob-2027\n' | su - bob -c kpasswd >/dev/null 2>&1
fi
rm -f /tmp/sol-bob
# three wrong passwords lock bob out; the right one is then refused too
for i in 1 2 3; do echo Wrong-2026 | KRB5CCNAME=FILE:/tmp/sol-bob kinit bob >/dev/null 2>&1; done
echo Harbor-Bob-2027 | KRB5CCNAME=FILE:/tmp/sol-bob kinit bob >/dev/null 2>&1
rm -f /tmp/sol-bob
$A "modprinc -unlock bob" >/dev/null 2>&1
true
