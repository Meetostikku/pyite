# Task 3: the HA test: one long session from admin1 to web1 through the pair, for 30 s (fw-a fails meanwhile)
mkdir -p /root/evidence
setsid nohup assess hatest --seconds 30 --save > /root/evidence/hatest.out 2>&1 < /dev/null &
