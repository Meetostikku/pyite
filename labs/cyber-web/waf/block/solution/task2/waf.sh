# Task 2: the false positive, as read in the audit log: which rule, which argument
mkdir -p /root/waf
cat > /root/waf/false-positive.txt <<'TXT'
request:  POST /checkout from 198.51.100.10 (client), a customer's delivery note
rules:    942350 (then 949110, the blocking evaluation, score 5)
argument: ARGS:note
why:      "; drop off" looks like an SQL statement after a semicolon (942350: MySQL UDF injection and other data/structure manipulation attempts)
TXT
