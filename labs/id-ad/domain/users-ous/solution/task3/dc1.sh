sid=$(samba-tool group show helpdesk --attributes=objectSid | sed -n 's/^objectSid: //p')
ace="(OA;CIIO;CR;00299570-246d-11d0-a768-00aa006e0529;bf967aba-0de6-11d0-a285-00aa003049e2;$sid)"
samba-tool dsacl get --objectdn=OU=Staff,DC=ad,DC=harbor,DC=test | grep -qF "$ace" ||
  samba-tool dsacl set --objectdn=OU=Staff,DC=ad,DC=harbor,DC=test --sddl="$ace" >/dev/null
