# Task 2: the scope (only srv1 talks to the attacker's addresses) and the playbook's severity:
# an administrator account (sudo) used by the attacker and an active command-and-control channel = 2 High.
f=/root/cases/IR-1.md
grep -q '^- Hosts:' $f || echo '- Hosts: srv1' >> $f
grep -q '^- Severity:' $f || echo '- Severity: 2 (High)' >> $f
