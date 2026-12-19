# Task 3: the checklist: a verdict and its evidence for every requirement
assess grid --save
e=/root/evidence
assess mark V-206694 "Not a Finding" "assess grid from every zone matches flows.txt: ext-assessor:$e/grid-ext-assessor.txt, admin1:$e/grid-admin1.txt"
assess mark V-206703 "Not a Finding" "spoofed inside sources from inet-scan never reached web1's sensor (firewall-site-edge Task 3); fw-a antispoof counters"
assess mark V-206704 "Not a Finding" "grids from staff1, guest1 and web1 to the outside zone: only proxy1 and dns1 leave; ext-assessor:$e/grid-ext-assessor.txt"
assess mark V-206707 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 to ext-assessor is closed"
assess mark V-264304 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 open on every firewall from admin1; closed from int-assessor and staff1 (their grids)"
assess mark V-223012 "Not a Finding" "assess rh0 app1 8080 from staff1: no answer, a plain SYN answered (firewall-site-internal Task 1)"
assess mark V-206713 "Not a Finding" "log1:$e/logcheck-log1.txt: every forbidden flow logged"
assess mark V-206678 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the action (DROP)"
assess mark V-206679 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the time the firewall logged it"
assess mark V-206681 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries SRC= and DST="
assess mark V-206699 "Not a Finding" "log1:$e/logcheck-log1.txt: lines arrive on log1 within 5 s"
assess mark V-206685 "Not a Finding" "log1:$e/logcheck-log1.txt reads /var/log/fw/tcp.log, what log1 received over TCP"
assess mark V-206696 "Not a Finding" "admin1:$e/hatest-admin1.txt: fw-a failed, fw-b held the addresses, the session survived, admin1's grid matched"
assess mark V-223011 "Not a Finding" "the traversal attack from inet-scan is blocked over IPv4 and IPv6 (Suricata fast.log on fw-a: Drop)"
assess mark V-206864 "Not a Finding" "the same test: the attack is blocked, clean requests answered 200"
assess mark V-206884 "Not a Finding" "fw-a queues the DMZ path without bypass; with Suricata stopped, ext-assessor got no answer from 192.0.2.80 (Task 2)"
assess checklist
