# Task 1: what the WAF did with each finding, and where the fix belongs
cat > /root/waf/decisions.md <<'MD'
| finding | what the WAF did | fix belongs in |
|---|---|---|
| sqli-login | blocked: 942100, score 5 | code |
| cmd-semicolon | blocked by virtual patch 1101 only; no CRS rule scores it | code |
| idor | passed: a valid request, no rule matched | code |
| coupon | passed: five valid requests, no rule matched | code |
| direct | never saw it: the requests went to shop around the WAF | firewall |
MD
