# the answers, read from log1 alone: the failed binds on dc1 name the account and the service that asked
mkdir -p /root/answers
# the office's day repeats every 30 s: wait (at most 5 min) until a person's failed bind has reached log1
for i in $(seq 150); do grep 'LDAP,simple bind' /var/log/office/dc1.log 2>/dev/null | grep 'NT_STATUS_WRONG_PASSWORD' | grep -qv 'CN=svc-' && break; sleep 2; done
f=$(grep 'LDAP,simple bind' /var/log/office/dc1.log | grep 'NT_STATUS_WRONG_PASSWORD' | grep -v 'CN=svc-')
echo "$f" | tail -2
u=$(echo "$f" | sed -n 's/.*mapped to \[HARBOR\].\[\([^]]*\)\].*/\1/p' | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')
echo "$u" > /root/answers/failing-user
echo "$f" | grep "\[$u\]" | grep -o 'remote host \[ipv4:[0-9.]*' | tail -1 | sed 's/.*ipv4://' > /root/answers/ldap-from
grep 'set / interface' /var/log/office/tacacs1.log | tail -1
grep -o 'ticket [0-9]*' /var/log/office/tacacs1.log | tail -1 | tr -dc 0-9 > /root/answers/r1-ticket
head /root/answers/*
