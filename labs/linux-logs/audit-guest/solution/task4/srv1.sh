# the two rules in a file of their own in rules.d, merged into audit.rules and loaded by augenrules
cat > /etc/audit/rules.d/70-local.rules <<'RULES'
# site rules: changes to sudo's policy, and files a logged-in user was refused
-w /etc/sudoers -p wa -k sudoers-change
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
RULES
augenrules --load
