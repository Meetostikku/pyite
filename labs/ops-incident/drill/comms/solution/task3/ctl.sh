# Task 3: the correction was posted in task 2 (the investigating update that starts with "Correction:")
. /usr/local/lib/sol-lib.sh
gitea
step "comms task3: start"
inc show | grep -q '^/status investigating: Correction' || inc say "/status investigating: Correction: the shop is not down for everyone. Some customers, depending on their Internet provider, cannot load it; others can. Next update in 30 minutes." || exit 1
true
step "comms task3: done"
