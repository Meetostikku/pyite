# one wrong password, into a scratch cache, then alice's real TGT
echo Wrong-2026 | su - alice -c 'kinit -c FILE:/tmp/w alice' >/dev/null 2>&1; rm -f /tmp/w
su - alice -c 'echo Alice-2026 | kinit alice' >/dev/null
