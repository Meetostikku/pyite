# dave's own changes through PAM and SSSD: Dave-Temp-2026 -> Harbor-Tide-2026 -> Gull-Rock-2026.
# passwd reads the three answers from printf. Safe to run twice: each step runs only from the password it expects.
W() { ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w "$1" >/dev/null 2>&1 </dev/null; }
W Dave-Temp-2026 && printf 'Dave-Temp-2026\nHarbor-Tide-2026\nHarbor-Tide-2026\n' | runuser -u dave -- passwd
W Harbor-Tide-2026 && printf 'Harbor-Tide-2026\nGull-Rock-2026\nGull-Rock-2026\n' | runuser -u dave -- passwd
W Gull-Rock-2026
