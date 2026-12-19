# Task 3 (siem): escalate the true positive: a "## Disposition" section in the case record
python3 - <<'PY'
import re
p = "/root/cases/SOC-1.md"
s = open(p).read()
s = re.sub(r"\n*## Disposition\n(?:(?!\n## ).)*", "", s, flags=re.S).rstrip("\n")
s += """

## Disposition

status: escalated
escalated_to: incident response
reason: 203.0.113.66 guessed deploy's password on srv1 and logged in (Accepted password); the account and srv1 must be treated as compromised
"""
open(p, "w").write(s)
PY
cat /root/cases/SOC-1.md
