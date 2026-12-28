# Task 2: the status page from investigating to monitoring, each update saying when the next one comes. The
# correction (task 3) is the investigating update here.
. /usr/local/lib/sol-lib.sh
gitea
step "comms task2: start"
inc show | grep -q '^/status monitoring' && exit 0
inc show | grep -q '^/status investigating: Correction' || inc say "/status investigating: Correction: the shop is not down for everyone. Some customers, depending on their Internet provider, cannot load it; others can. We are working on it. Next update in 30 minutes." || exit 1
sleep 5
inc say "/status monitoring: The shop loads again for every customer. We are watching it closely while we finish the fix. Next update in 30 minutes." || exit 1
bots; step "comms task2: waiting for statuspage to confirm three updates"; c1() { [ "$(inc show | grep -c '^Status page updated')" -ge 3 ]; }; waitfor "statuspage to confirm three updates" 60 c1
step "comms task2: done"
