# Task 1: the findings, one block per requirement a test failed (the tests ran from the nodes named in evidence)
cat > /root/findings.txt <<'F'
# Findings: firewall-site assessment
requirement: V-206694
finding: from staff1, app1 answers on tcp/22 as well as the planned tcp/8080 (IPv4 and IPv6); fw-core lets staff reach every port of app1
severity: high (CAT I)
evidence: staff1:/root/evidence/grid-staff1.txt

requirement: V-206704
finding: web1 opens connections to the Internet over IPv6 (every port tried); over IPv4 it reaches nothing, as planned
severity: medium (CAT II)
evidence: web1:/root/evidence/grid-web1.txt

requirement: V-206685
finding: fw-core's deny lines don't arrive in log1's TCP log; they arrive in /var/log/fw/udp.log, so fw-core sends syslog over UDP
severity: medium (CAT II)
evidence: log1:/root/evidence/logcheck-log1.txt

requirement: V-223012
finding: app1 answers a SYN with an IPv6 type 0 routing header from staff1; fw-core doesn't drop it
severity: medium (CAT II)
evidence: staff1: assess rh0 app1 8080 (answered)

requirement: V-264304
finding: fw-b's own outside addresses 203.0.113.3 and 2001:db8:ff::3 answer tcp/22 from the Internet; fw-a's don't, so the two rule sets differ
severity: medium (CAT II)
evidence: ext-assessor:/root/evidence/grid-ext-assessor.txt

requirement: V-223011
finding: the path traversal from the Internet is blocked over IPv4 but reaches web1 over IPv6 (404 from web1): IPv6 isn't inspected. Also fails V-206864.
severity: medium (CAT II)
evidence: inet-scan: Test your defense: path traversal on web1; fw-a /var/log/suricata/fast.log shows the IPv4 drop only
F
cat /root/findings.txt
