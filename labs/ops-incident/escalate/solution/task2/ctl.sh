# Task 2: the severity decision, while both probes are clean: SEV-2 stays (mitigated, not resolved; one path)
. /usr/local/lib/sol-lib.sh
gitea
step "task2: start"
inc show | grep -qE '^[0-9T:-]{19}Z severity: SEV-2 stays' && exit 0
inc tl "severity: SEV-2 stays. No customer probe fails now, so the table's first true row alone would say SEV-4, but the incident is mitigated, not resolved: the cause is unknown and the shop runs on one path. The tracker's rule keeps the severity until it is resolved." || exit 1
step "task2: done"
