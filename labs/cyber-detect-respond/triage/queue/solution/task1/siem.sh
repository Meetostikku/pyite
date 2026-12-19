# Task 1 (siem): the verdict on each alert in the queue, as a "## Queue" section in the case record
mkdir -p /root/cases; touch /root/cases/SOC-1.md
python3 - <<'PY'
import re
p = "/root/cases/SOC-1.md"
s = open(p).read()
s = re.sub(r"\n*## Queue\n(?:(?!\n## ).)*", "", s, flags=re.S).rstrip("\n")
s += """

## Queue

- SSHBruteForce 203.0.113.66: true-positive
- IDSAlertAndSSHFailures 203.0.113.66: duplicate
- SSHBruteForce 192.168.40.30: false-positive
- FirewallPortScan 203.0.113.50: benign
"""
open(p, "w").write(s)
PY
cat /root/cases/SOC-1.md
