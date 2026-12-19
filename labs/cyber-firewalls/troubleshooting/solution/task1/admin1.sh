# Ticket 1: the HA test, one long session from admin1 to web1 through the pair for 30 s. It starts once
# both firewalls run the fixed sync (their steps follow this one); fw-a fails meanwhile.
mkdir -p /root/evidence
rm -f /root/evidence/hatest-admin1.txt
setsid nohup sh -c 'sleep 8; assess hatest --seconds 30 --save' > /root/evidence/hatest.out 2>&1 < /dev/null &
